# Private deployment configuration

The checked-in configuration builds only with example identifiers. Both app
and extension read the same expanded build settings through their Info.plists.
Simulator CI uses no signing credentials and clears generated signing overrides.

## Protected TestFlight configuration

Create exactly one Environment secret, `INSULINOCR_BUILD_CONFIG`, in the reviewed
`testflight` Environment. Its JSON object requires these five fields:

```json
{
  "app_identifier": "com.yourcompany.insulinocr",
  "share_identifier": "com.yourcompany.insulinocr.share",
  "app_group": "group.com.yourcompany.insulinocr",
  "cloudkit_container": "iCloud.com.yourcompany.insulinocr",
  "match_git_url": "https://github.com/your-organization/private-signing.git"
}
```

An optional `match_git_branch` field selects an existing signing branch, for
example `"master"`. Omitting it preserves the legacy `"main"` default. Both
Fastlane lanes and Match use this same value. The branch must be a nonempty,
validated Git branch name; it is never used as an Xcode build setting. Selecting
a branch does not create or change that branch, certificates or profiles.
Existing per-app App Store profiles must still be present, and the existing
password must decrypt the selected store. A repository switch alone does not
supply missing profiles.

Use the already registered identifiers and existing private signing repository.
Do not put tokens in the URL. Team identity comes from the existing `TEAMID`
secret; it is deliberately absent from this JSON. Example identifiers and the
simulator team are rejected for signing.

Reuse the authorized organization secrets `FASTLANE_KEY_ID`, `FASTLANE_ISSUER_ID`,
`FASTLANE_KEY` (raw PEM), `TEAMID`, `GH_PAT` and `MATCH_PASSWORD`. Their repository
visibility and the token's read access must be checked before activation. The
build workflow reads Match only; an incompatible password stops delivery.
The separate, explicitly approved setup actions can add the app identifiers and
the two app profiles using the existing certificate. They never create or revoke
certificates or API keys. See [four-stage delivery](FOUR_STAGE_DELIVERY.md).

The Environment's deployment-branch restriction (`main`, `dev`) protects this
configuration secret; the Environment has no required reviewers, so anyone who
can push to `dev` or `main` can start a delivery. It does not restrict
organization secrets independently referenced by other workflows. Limit write
access to trusted maintainers, inspect inherited permissions and protect main.
Fork pull requests receive no signing credentials. Do not use pull_request_target.
Workflow inputs and release notes are not confidential storage; use generic
release descriptions and keep patient-specific TestFlight feedback private.

The manual workflow has no mode selection and delivers an experimental
internal QA build; release notes are optional and default to the delivered
commit subject. A read-only signing check without upload is **3. Prepare App
Profiles** in its default `check` mode.

Only the final signing step receives credentials. Private identifier
values and derived authentication are masked before any build output, and
Fastlane runs with its normal public log in this step; secrets are masked by
GitHub. Actions 1–3 keep their private signing log.
No signed packages, signing logs or profiles are uploaded as Actions artifacts.
In actions 1–3, public errors contain only allowlisted stage/code tokens, such as
`stage=match code=match_decryption_failed`. Underlying messages, repository URLs,
identifiers and credentials never become diagnostic fields. An unclassified
Match failure remains `match_failed` and requires private investigation; do not
paste private logs into public issues. Do not enable shell tracing or add environment-dump steps.

## Authorized local delivery

Store the same JSON in an ignored `*.build-config.json` file with mode 0600 and
set `INSULINOCR_BUILD_CONFIG_FILE` to its path. Supply the existing Apple and
Match credentials privately. `bundle exec fastlane ios beta` first tests with
public simulator identifiers, then creates an ignored mode-0600
`Config/Local.generated.xcconfig` for device signing. Never commit that file.
The local signing setup lane is opt-in and must not be used to repair a CI
credential failure automatically.

For Xcode device development, generate the private override without contacting
Apple or changing signing assets, then open the generated project:

```sh
bundle exec ruby -r ./fastlane/lib/insulinocr_build_configuration -e 'InsulinOCRBuildConfiguration.prepare(Dir.pwd, signing: true)'
xcodegen generate --spec project.yml
open InsulinOCR.xcodeproj
```

The public workflow deliberately contains no concrete owner deployment values.
Changing identifiers requires existing matching Apple capabilities and profiles;
it does not register them automatically. CloudKit and physical-device acceptance
remain separate release requirements.
