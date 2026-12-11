# Where these samples come from

They are examples of responses in GitHub's description of its REST API:

- repository: https://github.com/github/rest-api-description
- commit: `96e7bb2a6ec9eef6ca66235fe2fd6cc19d438f39`
- file: `descriptions/api.github.com/api.github.com.2026-03-10.json`
  (SHA-256 `fdd295336f4167778a06084bf5063b756a9ef2109354ac687ab1463e45a45236`)

Each sample is the `value` of an example in `components.examples` of that
file, or for a list the first item of it, written as Python's
`json.dumps(value, indent=2)` followed by a newline:

| File                             | Example                     | SHA-256 of the file                                                |
| -------------------------------- | --------------------------- | ------------------------------------------------------------------ |
| `issue.json`                     | `issue`                     | `7e1909ab2f3684165a7a16de90b64769dd210d6a25dffec5e0580e8954b590e4` |
| `issue-with-pinned-comment.json` | `issue-with-pinned-comment` | `576eba31f540227f75e94b8e68984852fd7b65fb06ddcdf2fffad0df0a458438` |
| `issue-items-0.json`             | `issue-items`, item 0       | `6de31d0e6ed0512733d692643e642890bbdd8ad8f940a290d1ab08e4286087fe` |
| `issue-with-repo-items-0.json`   | `issue-with-repo-items`, item 0 | `93defeaf887e1d1f0a90d980869ea15569e09a642f70152ead106ea6e9aa1470` |

`python3 tools/examples.py samples` fetches the file at that commit and checks
that every sample is still the example it names.

The repository is under the MIT License; `LICENSE.md` is its licence, copied
from the same commit.
