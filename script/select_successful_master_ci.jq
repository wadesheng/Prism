def single_line_string:
  try (
    type == "string"
      and (test("[\r\n]") | not)
  ) catch false;

def positive_integer:
  try (
    type == "number"
      and . > 0
      and floor == .
  ) catch false;

def valid_run($repo):
  try (
    type == "object"
      and (.id | positive_integer)
      and ([
        .head_sha,
        .head_branch,
        .event,
        .status,
        .conclusion,
        .html_url,
        .created_at
      ] | all(single_line_string))
      and (.head_sha | test("^[0-9A-Fa-f]{40}$"))
      and (
        .html_url
          == ("https://github.com/" + $repo + "/actions/runs/" + (.id | tostring))
      )
  ) catch false;

if type != "object" then
  empty
elif (.workflow_runs | type) != "array" then
  empty
elif (.workflow_runs | all(valid_run($repo))) != true then
  empty
else
  [
    .workflow_runs[]
    | select(
        .head_sha == $sha
          and .head_branch == "master"
          and .event == "push"
          and .status == "completed"
          and .conclusion == "success"
      )
  ]
  | sort_by(.created_at)
  | if length == 0 then empty else last end
end
