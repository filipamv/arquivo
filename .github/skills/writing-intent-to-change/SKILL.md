---
name: writing-intent-to-change
description: When Filipa asks you to write a plan, follow this schema.
---

When I ask you to write a plan, follow this schema presented below. I call it an "intent to change".

An intent to change is a record that condenses our intentions surrounding a code change so that future readers may understand our goals and constraints.

Guidelines:
- Plans are encouraged to cite previous plans but must never cite future, unpublished ones.
- Plans may cite durable artifacts – issues, pull requests, commit sha ids – but never ephemeral ones (e.g. branch names.)
- Plans may never reference our session context, which will not be available for our readers.
- It can take a few attempts to get the tone/substance right. Write the first version, then read it again and if need be rewrite it once or twice with a cold reader in mind. 


Filename format: yyyy-mm-dd-title-here/README.md

Schema:
```
# Title
**Date:** yyyy-mm-dd **Author:** [model#session]
## Outcome
## Motivation
## Design
## Non-goals
## Verification
## Discussion
## Decisions
```

title: 
Ideally A Short Declarative Sentence Like "Add Live Reloading"

outcome:
A few sentences that describe the new behaviour; for example: When editing a file on disk, the file change is detected and auto-imported by arquivo. That way, a user can edit an entry using a code editor, and see the changes on refresh.

motivation:
A few short paragraphs summarizing our conversation and the _intention_ behind my change. Why do I want this? What am I trying to achieve?

design:
overview of the architecture or specific changes you think will be necessary.

non-goals:
optional; work deemed out of scope, or detours we should avoid.

verification:
optional but encouraged; a description of how we will know we have achieved our goals. a checklist of acceptance criteria or tests to be implemented.

discussion:
a list of open questions, design issues, or refinements that we discussed.

decisions:
a dated log of running decisions you made during implementation: what changed after the plan. especially note items to follow up on.
