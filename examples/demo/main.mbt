// Reads GitHub issues with the types that json2mbt wrote in github_issue/,
// says what each one is, and checks that it encodes and decodes to the same
// issue again.

///|
fn describe(issue : @github_issue.Issue) -> String {
  let labels = issue.labels.map(label => label.name).join(", ")
  let parts = [
    "#\{issue.number} \"\{issue.title}\" by \{issue.user.login}",
    issue.state,
    "labels: \{labels}",
    count(issue.assignees.length(), "assignee"),
  ]
  if issue.repository is Some(repository) {
    parts.push("in \{repository.full_name}")
  }
  if issue.pinned_comment is Some(comment) {
    parts.push("comment pinned by \{comment.pin.pinned_by.login}")
  }
  parts.join(", ")
}

///|
fn count(n : Int32, noun : String) -> String {
  if n == 1 {
    "1 \{noun}"
  } else {
    "\{n} \{noun}s"
  }
}

///|
/// Reads an issue, or says why it cannot.
fn read_issue(path : String) -> Result[@github_issue.Issue, String] {
  let text = @fs.read_file_to_string(path) catch {
    IOError(reason) => return Err(reason)
  }
  // The text of numbers is kept, so that an Int64 gets every digit.
  let json = @json.parse(text, preserve_number_repr=true) catch {
    error => return Err("not JSON: \{error}")
  }
  let issue : @github_issue.Issue = @json.from_json(json) catch {
    JsonDecodeError((path, message)) =>
      return Err("not an issue at \{path}: \{message}")
  }
  Ok(issue)
}

///|
/// How many of the first arguments are the program: Node counts itself too.
#cfg(target="js")
let program_arguments : Int32 = 2

///|
#cfg(not(target="js"))
let program_arguments : Int32 = 1

///|
fn main {
  let arguments = @env.args()
  let mut failed = false
  for path in arguments[arguments.length().min(program_arguments):] {
    match read_issue(path) {
      Ok(issue) => {
        println("\{path}: \{describe(issue)}")
        let again : @github_issue.Issue = @json.from_json(
          @json.ToJson::to_json(issue),
        ) catch {
          _ => {
            println("\{path}: does not decode once encoded")
            failed = true
            continue
          }
        }
        if again != issue {
          println("\{path}: comes back different")
          failed = true
        }
      }
      Err(reason) => {
        println("\{path}: \{reason}")
        failed = true
      }
    }
  }
  if failed {
    @env.exit(1)
  }
}
