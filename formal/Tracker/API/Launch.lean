import Tracker.Model.Core

namespace Tracker.API.Launch

open Tracker.Model

/-- Operating system descriptor targets for standard streams and child redirection. -/
inductive DescriptorTarget where
  | nullDevice
  | file (path : String)
  | pipe (id : Nat)
  deriving DecidableEq, Repr

/-- Standard stream configuration for a spawned process. -/
structure ProcessDescriptors where
  stdin : DescriptorTarget
  stdout : DescriptorTarget
  stderr : DescriptorTarget
  deriving DecidableEq, Repr

/-- The API parent process standard output stream used for JSON protocol responses. -/
def parentStdout : DescriptorTarget := .pipe 1

/-- The API parent process standard error stream used for system logging. -/
def parentStderr : DescriptorTarget := .pipe 2

/-- Descriptor environment contract for spawned UI children: null stdin/stdout and isolated file stderr. -/
def childLaunchDescriptors (logPath : String) : ProcessDescriptors :=
  { stdin := .nullDevice
    stdout := .nullDevice
    stderr := .file logPath }

/-- State transition modeling bytes written to a specific descriptor target. -/
def appendBytes (target : DescriptorTarget) (bytes : List UInt8)
    (stream : DescriptorTarget → List UInt8) : (DescriptorTarget → List UInt8) :=
  fun t => if t == target then stream t ++ bytes else stream t

/-! ### Theorems for API-04 -/

/-- Child process standard input is configured to null device. -/
theorem child_stdin_is_null (logPath : String) :
    (childLaunchDescriptors logPath).stdin = .nullDevice := rfl

/-- Child process standard output is configured to null device. -/
theorem child_stdout_is_null (logPath : String) :
    (childLaunchDescriptors logPath).stdout = .nullDevice := rfl

/-- Child process standard error is configured to the dedicated log file. -/
theorem child_stderr_is_file (logPath : String) :
    (childLaunchDescriptors logPath).stderr = .file logPath := rfl

/-- Child standard output cannot write to or alter the parent API stdout stream. -/
theorem child_stdout_disjoint_from_parent (logPath : String) (bytes : List UInt8)
    (stream : DescriptorTarget → List UInt8) :
    appendBytes (childLaunchDescriptors logPath).stdout bytes stream parentStdout = stream parentStdout := by
  simp [appendBytes, childLaunchDescriptors, parentStdout]

/-- Child standard error cannot write to or alter the parent API stdout stream. -/
theorem child_stderr_disjoint_from_parent (logPath : String) (bytes : List UInt8)
    (stream : DescriptorTarget → List UInt8) :
    appendBytes (childLaunchDescriptors logPath).stderr bytes stream parentStdout = stream parentStdout := by
  simp [appendBytes, childLaunchDescriptors, parentStdout]

/-- Child standard error cannot write to or alter the parent API stderr stream. -/
theorem child_stderr_disjoint_from_parent_err (logPath : String) (bytes : List UInt8)
    (stream : DescriptorTarget → List UInt8) :
    appendBytes (childLaunchDescriptors logPath).stderr bytes stream parentStderr = stream parentStderr := by
  simp [appendBytes, childLaunchDescriptors, parentStderr]

/-- Child standard error writes exclusively to the declared log file target. -/
theorem child_stderr_isolated_to_log (logPath : String) (bytes : List UInt8)
    (stream : DescriptorTarget → List UInt8) :
    appendBytes (childLaunchDescriptors logPath).stderr bytes stream (.file logPath) =
    stream (.file logPath) ++ bytes := by
  simp [appendBytes, childLaunchDescriptors]

/-- API JSON response on parentStdout is uncontaminated by concurrent child stdout and stderr output. -/
theorem api_response_uncontaminated (logPath : String) (apiBytes childOut childErr : List UInt8)
    (stream : DescriptorTarget → List UInt8) :
    let s1 := appendBytes parentStdout apiBytes stream
    let s2 := appendBytes (childLaunchDescriptors logPath).stdout childOut s1
    let s3 := appendBytes (childLaunchDescriptors logPath).stderr childErr s2
    s3 parentStdout = stream parentStdout ++ apiBytes := by
  simp [appendBytes, childLaunchDescriptors, parentStdout]

/-- Headline theorem for API-04: child stdout/stderr cannot append to API stdout and child stderr is isolated to log. -/
theorem protocol_descriptor_separation (logPath : String) (apiBytes childOut childErr : List UInt8)
    (stream : DescriptorTarget → List UInt8) :
    let s1 := appendBytes parentStdout apiBytes stream
    let s2 := appendBytes (childLaunchDescriptors logPath).stdout childOut s1
    let s3 := appendBytes (childLaunchDescriptors logPath).stderr childErr s2
    s3 parentStdout = stream parentStdout ++ apiBytes ∧
    appendBytes (childLaunchDescriptors logPath).stderr childErr stream (.file logPath) =
      stream (.file logPath) ++ childErr := by
  exact ⟨api_response_uncontaminated logPath apiBytes childOut childErr stream,
         child_stderr_isolated_to_log logPath childErr stream⟩

end Tracker.API.Launch
