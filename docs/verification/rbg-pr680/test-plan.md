# Test plan

Every testCase records origin (pr-added / pr-modified / existing /
reviewer-added), purposes (premise / root-cause / acceptance / regression),
layer (unit / integration / kubernetes), its execution matrix expectations,
and bounded cleanup. Cases follow the local-command adapter contract: read
`AC_*` variables, write `$AC_RESULT_FILE`.

| id | title | layer | env | expectations | cleanup |
|---|---|---|---|---|---|
