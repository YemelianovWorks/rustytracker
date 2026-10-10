use std::{io::Write, path::PathBuf};

pub fn milkytracker_fixture_root() -> Option<PathBuf> {
    if let Some(root) = std::env::var_os("MILKYTRACKER_ROOT") {
        let root = PathBuf::from(root);
        let candidates = [root.join("resources/music"), root];
        return candidates.into_iter().find(|path| path.is_dir());
    }

    let sibling =
        PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../../MilkyTracker/resources/music");
    sibling.is_dir().then_some(sibling)
}

#[track_caller]
pub fn milkytracker_fixtures_available() -> bool {
    if milkytracker_fixture_root().is_some() {
        return true;
    }
    if std::env::var("MILKYTRACKER_REQUIRE_FIXTURES").is_ok_and(|value| value == "1") {
        panic!("required MilkyTracker fixtures missing; set MILKYTRACKER_ROOT to the pinned reference checkout");
    }
    let _ = writeln!(std::io::stderr(), "SKIPPED reference coverage at {}: MilkyTracker fixtures unavailable; set MILKYTRACKER_ROOT (CI requires them)", std::panic::Location::caller());
    false
}

pub fn milkytracker_fixture_path(file_name: &str) -> PathBuf {
    let path = milkytracker_fixture_root()
        .expect("MilkyTracker fixtures not found; set MILKYTRACKER_ROOT or clone MilkyTracker next to rustytracker")
        .join(file_name);
    assert!(
        path.is_file(),
        "reference fixture missing: {}",
        path.display()
    );
    path
}
