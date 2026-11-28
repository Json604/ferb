//! RUN-485: the runtime's own compaction is the safety net at 245k tokens, or 90% of a smaller model's window, so it
//! always sits above the fresh run (ORCH-760: 200k or 70%).

use ferb_core::types::ModelLimits;
use ferb_worker::fresh_run::{net, threshold};

fn window(context_window: i64) -> ModelLimits {
    ModelLimits {
        model: "m".into(),
        context_window,
        max_output: 32_000,
        source: "test".into(),
        window_includes_output: true,
        max_input_chars: None,
    }
}

// decision: RUN-485
#[test]
fn the_net_is_245k_or_90_percent_of_a_smaller_window_and_always_above_the_fresh_run() {
    assert_eq!(net(&window(1_000_000)), 245_000);
    assert_eq!(net(&window(400_000)), 245_000);
    assert_eq!(net(&window(272_000)), 244_800);
    // Codex's catalog window as FERB reads it (272,000 x 95%)
    assert_eq!(net(&window(258_400)), 232_560);
    assert_eq!(net(&window(200_000)), 180_000);
    assert_eq!(net(&window(128_000)), 115_200);
    for w in [
        8_000, 64_000, 128_000, 200_000, 258_400, 285_714, 300_000, 400_000, 1_000_000, 2_000_000,
    ] {
        let l = window(w);
        assert!(
            net(&l) > threshold(&l),
            "window {w}: net {} fresh run {}",
            net(&l),
            threshold(&l)
        );
        assert!(net(&l) <= w, "window {w}");
    }
}
