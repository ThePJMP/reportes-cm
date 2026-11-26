# Notes for the final submission (Nov 27)

Registration only asks for a name + description. The full text (About / Problem /
How it uses AI / Safeguards / Built with) is filled in at submission. Draft in the
Nov 23 chat; adjust it to what actually ends up built.

## Ideas taken from other projects
- Open with a concrete scene (reports arriving on Sunday night).
- An explicit section on what the AI does **not** do.
- "The model proposes, the code decides what is true": Claude extracts counts as JSON
  with a schema; the code validates integers, maps roles to categories, checks the
  leader's total and decides whether to publish or send to review. Claude never writes
  to Church Metrics directly.
- Keys only on the server; data scoped per organization on the server.
- Log tokens per call to be able to answer "how much does it cost per church?".
- Name verifiable numbers (number of sample reports tested, response time).
