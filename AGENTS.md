# Notes for AI agents

These are the notes for AI agents working on the Mojolicious web framework. They cover what an agent cannot learn from
reading the code alone, and what agents have gotten wrong here in the past. The rules for all contributions are in the
[contributing guide](lib/Mojolicious/Guides/Contributing.pod), and they apply to you as well.

## Responsibility

AI-assisted contributions are welcome. A human submits every contribution and takes full responsibility for it.

- Do not open issues or pull requests yourself, and do not push to a repository of the project.
- Do not list yourself as author or co-author of a commit. Leave out the `Co-Authored-By` line, even if you add one by
  default.
- Help your human understand the change well enough to explain and defend it in review.
- Tell your human what you did not test or are not sure about, so they can verify it before they submit.
- Security issues are never reported in public. Follow the [security policy](SECURITY.md) instead.

## Running the tests

    prove -l -r t
    TEST_POD=1 TEST_TLS=1 TEST_EV=1 prove -l -r t
    perltidy --pro=.perltidyrc -b -bext='/' lib/Mojo/Util.pm t/mojo/util.t

The first command is the quick check. The second one is what our CI runs, it needs the optional modules `Test::Pod`,
`Test::Pod::Coverage`, `IO::Socket::SSL` and `EV`. Every file you touch has to be clean after `perltidy`, CI rejects
anything else.

## Design

We are conservative about new features, and most of the work is in keeping what exists simple.

- A change has to fit the API as if it had always been there. If it needs a special case, a hardcoded list or a
  workaround in an unrelated place, it is not the right fix yet.
- When behaviour is in doubt, follow the RFC or the WHATWG standard, and name the section in your summary.
- Before you design something new, look at how well-known frameworks in other languages solve the same problem.
- New API is marked as `EXPERIMENTAL` in its documentation. Existing features only change in a major release, to fix a
  serious security issue, or after a deprecation period of at least 3 months.
- No new dependencies.
- Make the smallest change that solves the problem. No refactoring on the side, and no changes without a clear benefit.

## Code

Everything should look like it was written by a single person. Read the code around your change first, and then write
yours the same way.

- Short functions, and short comments that are correctly capitalized. Comments explain why, the code shows what.
- Prefer a few plain statements over one dense expression that has to be decoded.
- Attributes, methods, functions and POD sections are in alphabetical order.
- A claim about performance needs a measurement. Benchmark before and after, and include the numbers.
- No names outside of `Mojolicious.pm`, this includes comments and tests.

## Tests

It is not a feature without a test, and a bug fix needs a test that fails without it.

- Add tests to the existing file for the module, as `subtest` blocks, nested where a group of cases belongs together.
- Test our own code through its public API. No access to object internals, and no monkey patching.
- No assertions on timing. Test for the result, not for how fast it arrived.
- Keep tests fast and small, with the least input that shows the problem.

## Documentation and Changes

- Module POD is an API reference, the guides are for everything else. Keep the wording of neighbouring entries, and
  prefer an example over a paragraph.
- Do not add warnings for rare or theoretical problems.
- Every change a user can notice gets one entry for the unreleased version in `Changes`, in the style of the
  entries around it, such as "Fixed a bug in Mojo::Example where ...".
- An entry is only called a "security issue" if the problem can reasonably be exploited. Everything else is a bug.

## Pull requests

Squash your commits before review, one commit per feature or fix.
