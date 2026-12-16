---
name: test-writing
description: Rules for writing, changing and running tests. Load before adding, editing or reviewing a test, before choosing which tests to run, and when a test fails or is flaky.
---

# Test rules

Use these rules to write, change and run tests. They aim at tests that catch every regression in the requested behaviour, with as few tests and as little run time as that takes. If the repository's own instructions set a different test convention, follow them.

## What to test
1. Assert the behaviour that the request or the public contract defines: return values, errors and state a caller can observe. Call the code through its public interface. Do not assert private state, internal calls or a copy of the implementation's logic.
2. Write the expected value as a literal. Do not compute it with the code under test.
3. Name each test after the behaviour it checks. Keep each test readable on its own.
4. Write one test for each behaviour the change adds or changes, and for each boundary or error case a caller can observe. Put input variants in one table-driven test.
5. Do not write a test per method or per branch, and do not aim at a coverage number. Skip trivial accessors, library behaviour and generated code.
6. Write the smallest test that can fail on the problem: one process, no network, no disk, no sleep. Add an integration test only when the behaviour lives in the connection between parts, such as configuration, a query or a wire format.
7. A bug fix includes a test that fails on the bug. Run it before the fix and check that it fails for the bug's reason, not for a typo or a missing import.

## Doubles and determinism
8. Use the real dependency when it is fast and deterministic. Otherwise prefer a fake to a mock. Always replace the network, the clock, randomness and side effects that cannot be undone (mail, payments).
9. Assert calls on a mock only when the calls are the behaviour. Never assert only that a mock returns what the test told it to return.
10. Do not add a method, flag or branch to production code only for tests. A parameter that injects a dependency is fine.
11. A test gives the same result on every run, in any order. Fix the clock, seed randomness and print the seed on failure. Each test creates and removes its own data.
12. Never wait with a fixed sleep. Wait for the event, or poll with a timeout.

## Running and failures
13. In the edit loop, run only the tests that cover the code you change. Before you report the work as done, run the full suite once, or the repository's check command. Say which part you skipped.
14. A failing test is a finding about the code: fix the code. Change the test only when the request changes the behaviour it asserts, and say so. If you think the test is wrong for another reason, stop and report the test, the output and why.
15. Never delete, skip or weaken a test to make it pass. Weakening includes a looser assertion, a wider tolerance, a caught exception and code that special-cases the test's input.
16. Before you call a failing test unrelated, show that it does not reach your change, or that it fails on the base commit too.
17. A test that fails and then passes on a rerun with no change is flaky. Rerun once at most. Record it where the repository tracks such items, and name it in your report.

## Sources
Kent Beck, "Test Desiderata"; "Software Engineering at Google" (O'Reilly, 2020), chapters 11-13 and 23; Martin Fowler, "Eradicating Non-Determinism in Tests" and "Mocks Aren't Stubs". The wording is this plugin's own.
