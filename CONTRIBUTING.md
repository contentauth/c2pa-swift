# Contributing

We welcome contributions to this project!

Before you start, we ask that you understand the following guidelines.

## Code of conduct

This project adheres to the Adobe [code of conduct](CODE_OF_CONDUCT.md). By participating,
you are expected to uphold this code. Please report unacceptable behavior to
[Grp-opensourceoffice@adobe.com](mailto:Grp-opensourceoffice@adobe.com).

## Have a question?

Start by filing an issue. The existing committers on this project work to reach
consensus around project direction and issue solutions within issue threads
(when appropriate).

### Current areas of work

Some broad categories of work (and thus things you might expect to change) are:

* We'll be reviewing and refining our APIs for ease of use and comprehension. We'd appreciate feedback on areas that you find confusing or unnecessarily difficult.
* We'll also be reviewing our APIs for compliance with best practices. 
* Our documentation is incomplete. We'll be working on refining the documentation.
* Our testing infrastructure is incomplete. We'll be working on improving test coverage, memory efficiency, and performance benchmarks.

### Desired feedback

We welcome feedback on:

* API design
* Prioritization of upcoming development, especially:
  * File format support
  * Assertion support
* Optimizations and performance concerns
* Bugs or non-compliance with the C2PA spec
* Additional platform support

## Contributor license agreement

All third-party contributions to this project must be accompanied by a signed contributor
license agreement. This gives Adobe permission to redistribute your contributions
as part of the project. [Sign our CLA](https://opensource.adobe.com/cla.html). You
only need to submit an Adobe CLA one time, so if you have submitted one previously,
you are good to go!

## Code reviews

All submissions should come in the form of pull requests and need to be reviewed
by project committers. Read [GitHub's pull request documentation](https://help.github.com/articles/about-pull-requests/)
for more information on sending pull requests.

Code submissions will need to pass all automated tests in place at the time of submission.
These include SwiftLint and the library test suites.

We encourage you to raise an issue in GitHub before starting work on a major addition to the library.
This will give us an opportunity to discuss API design and avoid duplicate efforts.

### Pull request titles and the changelog

Pull requests are squash-merged, so the title of a pull request that targets a long-lived branch such as _main_ or a release-specific branch becomes the commit subject, and the commit subject becomes a line in [CHANGELOG.md](CHANGELOG.md) when the next release is made. Write the title for someone reading the changelog to decide whether to upgrade.

Titles follow [conventional commits](https://www.conventionalcommits.org/en/v1.0.0/#specification). The first word of the title is one of the following types, in lowercase:

  * `build`
  * `chore`
  * `ci`
  * `docs`
  * `feat`
  * `fix`
  * `perf`
  * `refactor`
  * `revert`
  * `style`
  * `test`

Optionally, but preferred, a scope can be added in parentheses after the type. The scope should be the name of the module or component that the commit affects, such as `builder`, `reader`, `signer`, `context` or `manifest`. The subject after the colon is in the imperative mood and has no trailing period. For example, `feat(reader): add crJSON output`.

If more detail is warranted, add a blank line and then continue with sentences (these sentences should be punctuated as such) and paragraphs as needed to provide that detail. There is no need to word-wrap this message.

#### Breaking changes

A change that makes code using the library stop compiling or behave differently is breaking: a removed or renamed API, a new required parameter, a stricter type such as a `@Sendable` closure, a raised toolchain, platform or dependency floor, or a c2pa-rs update that changes what signing or reading accepts. Mark it with `!` after the type or scope, and say what breaks in a `BREAKING CHANGE:` paragraph in the squash commit body:

```text
feat(builder)!: sign through the context's signer

BREAKING CHANGE: Builder.signDataHashedEmbeddable(signer:dataHash:format:asset:) is removed. Set the signer on the C2PAContext and call signEmbeddable(format:).
```

Either marker puts `[**breaking**]` in front of the changelog line, and a breaking change bumps the minor version until 1.0.0.

#### How titles become changelog lines

The release workflow generates each release's section of the changelog with [git-cliff](https://git-cliff.org) (configured in `cliff.toml`) from the commits since the previous release, grouped by type:

| Type | Changelog group |
| --- | --- |
| `feat` | Added |
| `fix` | Fixed |
| `docs` | Documented |
| `chore` that updates c2pa-rs | Updated dependencies |
| any other `chore`, unless breaking | left out |
| anything else | Other |

The section also names the c2pa-rs version the release pins, from `C2PA_VERSION` in `Configurations/Base.xcconfig`. The same text becomes the GitHub release notes, which cannot be edited once a release is published, so check them first by running the release workflow with `preview` (see [Releases](docs/project-contributions.md#releases)).

#### Hand-written notes

Do not add the per-change lines to `CHANGELOG.md` yourself; they are generated. When a change needs more than one line to explain, chiefly a breaking change that needs migration steps, add a note under `## [Unreleased]` in `CHANGELOG.md` in the same pull request, under an `### Upgrading` heading. The release moves those notes into its section, above the generated lines.

A change that moves `C2PA_VERSION` in `Configurations/Base.xcconfig` also needs a short summary of what consumers of this library gain or must change with the new c2pa-rs, under a `### Changes from c2pa-rs` heading in `## [Unreleased]`. The release then adds the relevant entries from c2pa-rs's own changelogs below the summary, and fails if the pin moved and there is no summary:

```markdown
### Changes from c2pa-rs

* Time-stamp and other HTTP requests now time out by default.
* A C2PA manifest that is cut short in a JPEG is now reported as incomplete instead of being read in part.
```

The conventional commit requirement does not apply to individual commits within a pull request, provided that those commits will be squashed when the PR is merged and the resulting squash commit does follow the conventional commit requirement. This may require the person merging the PR to verify the commit message syntax, including the `!` for a breaking change, when performing the squash merge.

TIP: For single-commit PRs, ensure the commit message conforms to the conventional commit requirement, since by default that will also be the title of the PR.

## From contributor to committer

We love contributions from our community! If you'd like to go a step beyond contributor
and become a committer with full write access and a say in the project, you must
be invited to the project. The existing committers employ an internal nomination
process that must reach lazy consensus (silence is approval) before invitations
are issued. If you feel you are qualified and want to get more deeply involved,
feel free to reach out to existing committers to have a conversation about that.

## Security issues

For information on reporting security issues, see [SECURITY.md](SECURITY.md).
