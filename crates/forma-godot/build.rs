//! Stamps the commit Forma is built from (`FORMA_COMMIT`), for `FormaCore::version`. Empty
//! outside a git checkout.

use std::process::Command;

fn main() {
    let git = |args: &[&str]| {
        Command::new("git")
            .args(args)
            .output()
            .ok()
            .filter(|o| o.status.success())
            .map(|o| String::from_utf8_lossy(&o.stdout).trim().to_owned())
            .unwrap_or_default()
    };
    println!(
        "cargo:rustc-env=FORMA_COMMIT={}",
        git(&["rev-parse", "--short=7", "HEAD"])
    );
    // Built again when the commit changes: HEAD, and the branch it points at.
    let head = git(&["rev-parse", "--git-path", "HEAD"]);
    if !head.is_empty() {
        println!("cargo:rerun-if-changed={head}");
        let branch = git(&["symbolic-ref", "-q", "HEAD"]);
        if !branch.is_empty() {
            println!(
                "cargo:rerun-if-changed={}",
                git(&["rev-parse", "--git-path", &branch])
            );
        }
    }
}
