//! RUN-492's named difference, shared by ferb-daemon's replays and ferbd's replay through the binary.

use serde_json::{json, Value};

/// RUN-492's named difference from Python (ENG-6): agy, a runtime Python never had, ends the runtimes' list in an error's
/// words and is the last row of `runtimes.status` (on a test's stand-in programs, not installed).
pub fn agy_added(expected: &str) -> Option<String> {
    const PY: &str = "codex, claude, anthropic, openai, google";
    let mut line = expected.to_string();
    let mut changed = false;
    if line.contains(PY) && !line.contains(&format!("{PY}, agy")) {
        line = line.replace(PY, &format!("{PY}, agy"));
        changed = true;
    }
    if line.contains("\"runtimes\": [{\"name\"") && !line.contains("\"name\": \"agy\"") {
        let mut v: Value = serde_json::from_str(&line).ok()?;
        if let Some(rows) = v
            .pointer_mut("/result/runtimes")
            .and_then(Value::as_array_mut)
        {
            rows.push(json!({"name": "agy", "usable": false,
                "fix": "agy isn't installed: install Google's Antigravity CLI and sign in with agy",
                "signed_in": false, "model": "gemini-4-neon", "effort": ""}));
            line = ferb_py::json::dumps(&v);
            changed = true;
        }
    }
    changed.then_some(line)
}

/// RUN-509's named difference from Python: `runtimes.models`' answer ends with `default_model`, the model FERB runs
/// on that connection when the owner chose none (the catalog's own). Known by its shape: an answer with `runtime`
/// and `default_efforts`. Every other byte of the recorded answer stays.
pub fn default_model_added(expected: &str) -> Option<String> {
    if !expected.contains("\"default_efforts\"") {
        return None;
    }
    let mut v: Value = serde_json::from_str(expected).ok()?;
    let result = v.get_mut("result")?.as_object_mut()?;
    let name = result.get("runtime")?.as_str()?.to_string();
    if !result.contains_key("default_efforts") || result.contains_key("default_model") {
        return None;
    }
    result.insert(
        "default_model".into(),
        json!(ferb_runtimes::catalog::default_model(&name)),
    );
    Some(ferb_py::json::dumps(&v))
}
