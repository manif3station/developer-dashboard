# Title
Editor wording: Tab sequence stops at CODE2, TITLE state line describes a hidden first line (Ada passes 25-26)

# Description
Two small wording faults bundled. Base master 1471e05e8b5b3c2a974873d14b758a29ce75e666. Mocks: ~/workspace/d2/ada/autopilot/pass-25/ and pass-26/ before/after HTML and PNG; artefact branch and picture published by Ada once ticket number exists.

# Problem statement
1. "How Tab works" ordered list ends CODE2 (App.pm 3277), but Tab seeds CODE3 upward without limit (App.pm 2645). The explaining panel implies a ceiling.
2. Present TITLE says "Present - first line labels the block" (App.pm 2548, directive-blind), but single-line TITLE is an input with prefix stripped (2719-2725); no label line exists.

# Evidence
Fresh 39,006 bytes, existing 36,879, both status 200, captured by Ada. List verbatim TITLE..CODE2. Rail/card say upward. TITLE input verified in render and code; 349 spec MD 90 pins contradiction. Duplicate live 18 Dec: 372,390,479,518,527,544-549,551,555,573-575,579,580,583-588,593,595,596,598,611,612,616-621,623 - none covers either.

# Steps to reproduce
1. Open editor fresh or existing, read How Tab works: stops CODE2. Press Tab from CODE2: CODE3 seeds.
2. Read TITLE block head above single-line input: first line labels the block, no such line.

# Possible solution
1. Last item: "CODE2, then CODE3 upward".
2. Single-line TITLE: "Present - the title of the page"; empty "Present - empty, the title of the page". Multi-line TITLE and all other blocks unchanged.

# Requirements
- Design itself is a requirement: exact strings above, mocks pass-25/pass-26, Ada eyeball at least 99 percent both views.
- No layout/behaviour change beyond one conditional in ddBlockStateText.
- Pins/spec moved same change: t/1128 tab list, t/1140, t/1124, 349 spec both forms; old-string grep reported.
- TDD order standing, coverage 98, reviewers and Hugo clean.

# Acceptance criteria
1. Guidance list ends "CODE2, then CODE3 upward" both views.
2. Single-line TITLE filled and empty forms exact; multi-line TITLE unchanged; other blocks unchanged.
3. Negative pins: bare CODE2 final item absent; TITLE input never carries first-line text.
4. Spec and pins true; proofs, reviewers, Hugo, Ada eyeball at least 99 percent at final head.
