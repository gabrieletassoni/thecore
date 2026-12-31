# Host apps are released by promoting a tested candidate, and a group token creates the stable tag

Merging a new version of a host app built its image, deployed it and created the stable tag in one go, before anyone had tested it. "Stable" said nothing about testing, nothing recorded who accepted a version, and every host app carried its own copy of the jobs. Decided in the spec [Release candidates and promotion for host apps](https://github.com/gabrieletassoni/thecore/issues/68).

**Decision**: on GitLab, the ATOM CI line (ADR 0011) releases a host app in two stages, from one file that the app includes, `ci/gitlab/host-release.yml`.

- **Release candidate.** A Maintainer creates the tag `X.Y.Z-rc.N` on `release/3`. Its pipeline validates the tag, runs every check again, builds `backend:X.Y.Z-rc.N` once, stores the release evidence under `X.Y.Z-rc.N` and updates the test server. The app inside already says `X.Y.Z`. Merging a version publishes nothing.
- **Promotion.** A Maintainer starts the manual job `atom-ci-promote` in that pipeline and gives the ticket that holds the testers' OK. The job does, in this order:
  1. **image**: `backend:X.Y.Z` gets the candidate's own manifest through the registry API, so the digest is the same and nothing is rebuilt;
  2. **evidence**: the files are copied to `X.Y.Z`, not generated again. A file with the candidate's tag in its name (the image SBOM) takes the stable name and gets a `.sha256` that names it, which is where the Installation SBOM looks for it (ADR 0016);
  3. **tag and Release**, in one call. The Release records the candidate, the digest, the ticket and who started the job. It is last, so its presence means that all the rest is in place.
- **Nothing is overwritten.** Everything is checked before the first step. A step already done with the same content is skipped, and other content stops the job. An interrupted promotion is therefore finished by starting it again, and a finished one is left as it is.
- **The tested image, proven.** A tag in the registry can be pushed again. The image SBOM, written right after the build and stored with the evidence, records the image's digest, and the job refuses a candidate whose digest in the registry is another one.
- **Only the highest candidate** of a version higher than the last stable one, with every blocking job and the test deploy green, can be promoted. The ticket is recorded and never looked up, because each Workspace has its own tracker.
- **The ticket is a variable of the manual job** (`TICKET`), not a GitLab job input. Job inputs need GitLab 18.10 and Runner 18.9, and their value is pasted into the script, where a variable is only data.
- **Who may promote.** Only Maintainers can create the tags `*` and `*-rc.*`, and GitLab then limits the manual jobs of those pipelines to them.
- **The stable tag and the Release are created with a group access token**, role Maintainer, scope `api`, in the protected and masked group variable `ATOM_CI_PROMOTION_TOKEN`. It is never a person's token.

## Why a group token and not a deploy key

A deploy key as the only one allowed to create stable tags would have made a tag by hand impossible. We tried it on a throwaway project (GitLab 19.7, Free tier), with the stable tags reserved to a deploy key:

| | Deploy key only | Maintainers, tag created with the group token |
| --- | --- | --- |
| A Maintainer or Owner creates a stable tag by hand | refused (an instance administrator still can) | possible |
| Creating the Release | **refused, 403** | works |
| A Maintainer starts the stable tag's manual job | **refused, 403** | works |

GitLab ties both the Release and the manual jobs of a tag to the right to create that tag, so the deploy key would have cost us the GitLab Release and the production deploy by hand. Do not repeat the trial unless GitLab changes that rule.

With the group token, a stable tag made by hand is possible but harmless. It publishes no image, the production deploy refuses it (below) and the nightly audit will report it (thecore#74).

## The production deploy

For cloud installations, the stable tag's pipeline has a manual job, `atom-ci-production-deploy` (thecore#72), only when the app has an active production target, `vendor/deploytargets/<provider>/docker_host`. It installs `backend:X.Y.Z` as published, after two checks:

- **The promotion made the tag.** GitLab's tags do not say who made them. The pipeline that a tag starts does, so the job must be in that pipeline, and its user and the Release's author must be the user of `ATOM_CI_PROMOTION_TOKEN`. That token must be a group's: whoever starts a manual job can give it variables, a token of their own included.
- **The image is the promoted one.** Its digest in the registry must be the one recorded in the Release.

## Considered options

- **The job's own token for the tag and the Release**: it acts as the person who started the job, so the tag would be a person's and could not be told from one made by hand.
- **Rebuild the image from the stable tag**: the customer would get an image that nobody tested.
- **`docker pull`, `tag` and `push`**: it moves every layer and needs a Docker daemon. The registry API moves only the manifest.
- **Refuse every stable tag that has no Release yet**: GitLab creates the tag before the Release, so an interrupted promotion can leave exactly that, and it would never finish. A tag on the candidate's own commit is therefore taken as the promotion's, a tag on another commit is refused.
- **Generate the evidence again for the stable version**: other timestamps and a newer vulnerability database, so it would describe a different moment from the one that was tested.
- **Read who made a tag from GitLab's events**: they are deleted after some years, and a stable version may be deployed later than that.
- **Ask a tracker whether the OK is there**: the line is public and shared by Workspaces with different trackers.

## Consequences

- **A candidate stores its evidence after its image**, not before as ADR 0016 has it: the evidence includes the image's SBOM and scan. It is stored before the test deploy, and the stable version still gets its evidence before its Release.
- **A version can be used up without being released.** When a promotion stops after the image and a new candidate then replaces the one promoted, `X.Y.Z` keeps the first one's image. The job refuses to overwrite it, and the release needs a new version.
- **Accepted limit**: whoever gets a CI change merged into `release/3` can use the token.
- The token expires, as every group access token does, and has to be renewed by rotating it, which keeps its user. A new token is another user: the production deploy then refuses the versions released with the old one, and a new version is needed. When it is missing or refused, the job says how to set it, and starting it again finishes the work.
- GitHub host apps and gems are not concerned: a gem has no candidate, and is stable as soon as its version reaches `release/3`.
- No real promotion has run yet. The pilot of the spec makes the first.
- New terms in `GLOSSARY.md`: **Promotion**, **Release candidate**, **Release evidence**, **Testers' OK**.
