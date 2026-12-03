//! APP-1166 (for APP-1165): the fix FERB offers beside a failure it tells the owner, made by code from the failure's own facts (an
//! account fact, a service fault, a blocker a tool's result named by its `code`), never from a model's words. One
//! place every route uses: a chat turn's failure, a stream's, a task's end.

use ferb_core::fix::{self, Fix};
use ferb_worker::errors::{ServiceKind, PLAN_LACKS_MODEL};
use ferb_worker::Error;
use serde_json::{Map, Value};

/// The account facts no model can change (ORCH-315, RUN-474).
fn account_problem(account: &str) -> bool {
    matches!(account, "usage_limit" | "signed_out") || account == PLAN_LACKS_MODEL
}

/// What FERB offers for a failure of `role`'s call, with `others` the other signed-in services: another service or
/// signing in again for an account fact; Try again (and another service) for a fault on the service's side; another
/// service for a request too large for this one; Try again for the rest.
pub fn for_error(e: &Error, role: &str, others: &[String]) -> Option<Fix> {
    match e {
        Error::Service(s) if account_problem(&s.account) => {
            Some(fix::account(&s.runtime, &s.account, role, others))
        }
        Error::Service(s) if s.kind == ServiceKind::Overflow => {
            fix::use_runtime_and_continue(&s.runtime, role, others)
        }
        Error::Service(s) if s.network => Some(fix::retry()),
        Error::Service(s) => Some(fix::service(&s.runtime, role, others)),
        Error::Ferb(ferb_core::errors::FerbError::InputTooLarge { .. }) => None,
        _ => Some(fix::retry()),
    }
}

/// A failed task's offer of another service (`runtime_switch`, ORCH-315) as its fix.
pub fn for_switch(offer: &Value) -> Option<Fix> {
    let runtime = offer.get("runtime")?.as_str()?;
    let word = |k: &str| offer.get(k).and_then(Value::as_str).unwrap_or_default();
    let choices: Vec<String> = offer
        .get("choices")
        .and_then(Value::as_array)
        .map(|a| {
            a.iter()
                .filter_map(|c| c.as_str().map(str::to_string))
                .collect()
        })
        .unwrap_or_default();
    let role = if word("role").is_empty() {
        "worker"
    } else {
        word("role")
    };
    Some(fix::account(runtime, word("problem"), role, &choices))
}

/// A failed task's fix: its account offer; else the blocker its last refused call named (with Try again for after);
/// else Try again.
pub fn for_task(offer: Option<&Value>, blocker: Option<&Map<String, Value>>) -> Fix {
    offer
        .and_then(for_switch)
        .or_else(|| blocker.and_then(fix::from_tool_result).map(Fix::and_retry))
        .unwrap_or_else(fix::retry)
}

#[cfg(test)]
mod tests {
    use super::*;
    use ferb_core::fix::FixKind;
    use ferb_worker::errors::ServiceError;
    use serde_json::json;

    // decision: APP-1166
    #[test]
    fn each_failure_gets_the_fix_its_facts_name() {
        let limit = Error::Service(ServiceError::new("x", "codex", false, "usage_limit"));
        let f = for_error(&limit, "orchestrator", &["claude".into()]).unwrap();
        assert_eq!(
            (f.kind, f.role.as_deref()),
            (FixKind::UseRuntimeAndContinue, Some("orchestrator"))
        );
        let fault = Error::Service(ServiceError::new("502", "claude", false, ""));
        let f = for_error(&fault, "worker", &["codex".into()]).unwrap();
        assert_eq!((f.kind, f.retry), (FixKind::UseRuntimeAndContinue, true));
        assert_eq!(
            for_error(&fault, "worker", &[]).unwrap().kind,
            FixKind::Retry
        );
        let offline = Error::Service(ServiceError::new("dns", "claude", true, ""));
        assert_eq!(
            for_error(&offline, "worker", &["codex".into()])
                .unwrap()
                .kind,
            FixKind::Retry
        );
        assert_eq!(
            for_error(&Error::Stalled { progressed: false }, "worker", &[])
                .unwrap()
                .kind,
            FixKind::Retry
        );
    }

    // decision: APP-1166, ORCH-315
    #[test]
    fn a_failed_task_offers_its_account_fix_else_its_blocker_else_try_again() {
        let offer =
            json!({"runtime": "claude", "problem": "signed_out", "role": "worker", "choices": []});
        assert_eq!(for_task(Some(&offer), None).label, "Sign In to Claude");
        let blocker = json!({"code": "needs_permission", "permission": "Automation", "bundle_id": "com.apple.Notes"});
        let f = for_task(None, blocker.as_object());
        assert_eq!(
            (f.kind, f.app.as_deref(), f.retry),
            (FixKind::OpenPane, Some("com.apple.Notes"), true)
        );
        assert_eq!(for_task(None, None).kind, FixKind::Retry);
    }
}
