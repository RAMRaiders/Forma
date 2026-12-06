//! The box's own programs: running them, Batocera's power commands.

use std::process::Command;

use crate::error::{Error, Result};

/// Runs the system's tools; a fake one in tests.
pub trait Shell: Send + Sync {
    /// Runs `program` to completion and returns its standard output.
    fn run(&self, program: &str, args: &[&str]) -> Result<String>;
}

/// Runs real programs. Errors name the program, never its arguments: those can hold a Wi-Fi
/// password.
pub struct SystemShell;

impl Shell for SystemShell {
    fn run(&self, program: &str, args: &[&str]) -> Result<String> {
        let out = Command::new(program)
            .args(args)
            .stdin(std::process::Stdio::null())
            .output()
            .map_err(|e| Error::Network(format!("could not run `{program}`: {e}")))?;
        if !out.status.success() {
            let stderr = String::from_utf8_lossy(&out.stderr);
            let why = stderr.lines().next().unwrap_or("no message");
            return Err(Error::Network(format!("`{program}` failed: {why}")));
        }
        Ok(String::from_utf8_lossy(&out.stdout).into_owned())
    }
}

/// Present on every Batocera install, and only there.
const BATOCERA_VERSION_FILE: &str = "/usr/share/batocera/batocera.version";

/// True on a Batocera box. Powering off, Batocera's settings and its services need one.
pub fn on_batocera() -> bool {
    std::path::Path::new(BATOCERA_VERSION_FILE).is_file()
}

/// What [`power`] does to the console.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Power {
    Restart,
    Shutdown,
}

impl Power {
    /// `restart` or `shutdown`, as themes and the shell name them.
    pub fn parse(action: &str) -> Result<Self> {
        match action {
            "restart" => Ok(Self::Restart),
            "shutdown" => Ok(Self::Shutdown),
            _ => Err(Error::Invalid(format!("unknown action `{action}`"))),
        }
    }

    /// `shutdown`'s arguments, as EmulationStation's own path ends in. Not through
    /// `batocera-es-swissknife`: it powers off only while EmulationStation is running.
    fn args(self) -> &'static [&'static str] {
        match self {
            Self::Restart => &["-r", "now"],
            Self::Shutdown => &["-P", "-h", "now"],
        }
    }
}

/// Restarts or powers off the console. Anywhere but Batocera it is refused: Forma must not
/// power off a development machine.
pub fn power(action: Power) -> Result<()> {
    if !on_batocera() {
        return Err(Error::Unsupported(format!(
            "{action:?} is only available on Batocera"
        )));
    }
    Command::new("shutdown")
        .args(action.args())
        .spawn()
        .map(drop)
        .map_err(|e| Error::Launch(format!("could not {action:?}: {e}")))
}
