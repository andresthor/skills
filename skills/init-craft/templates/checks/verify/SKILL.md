---
name: verify
description: >-
  See a change to {{repo}} working for real, not only in tests: start it, feed it test data, and check
  the result the user would see. Use before saying a change works, before opening a PR, and whenever
  asked to "verify", "try it", "run it", "check it live" or "show it works" in this repo.
metadata:
  version: 1.0.0
---

# Verify {{repo}}

`scripts/check.sh` proves the code builds and its tests pass. This proves the change does what it's for. Report the live fact you saw (a line of output, a row on the page, a status line), not only that the steps ran.

## Start it

<!-- fill: the commands that build and start the app or tool from a clean checkout, on a port or path that can't collide with a deployed copy -->

## Test data

<!-- fill: where test data lives or how to make it; never point at the user's real data -->

## Check

<!-- fill: per kind of change, what to look at and what "works" looks like. For a UI, the viewports to check; for a CLI, the commands and the output to expect -->

## Stop it

<!-- fill: how to stop what you started and remove the test data -->
