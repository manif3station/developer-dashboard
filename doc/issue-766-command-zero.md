# Issue 766: Command Named `0`

Command names are strings. The literal name `0` is valid and must not be
confused with an absent or empty name.

## Supported command roads

- Skill command: `cli/0`, invoked with `d2 example-skill.0`.
- Top-level custom command: `cli/0`, invoked with `d2 0`.
- Hooks: `cli/0.d` runs before its matching command on CLI and WebSocket roads.
- Lookup and discovery: `d2 which 0`, `d2 which example-skill.0`, skill usage,
  suggestions and shell completion include the command.

Ordinary command names continue to dispatch normally. Empty and missing
command names keep their existing refusal behaviour. Public top-level command
and hook lookup validates path segments so traversal cannot reach a sibling of
the CLI root.

The focused regression test is `t/1279-issue766-command-zero.t`. Run it with:

```sh
prove -b -j 10 -lv t/1279-issue766-command-zero.t
```
