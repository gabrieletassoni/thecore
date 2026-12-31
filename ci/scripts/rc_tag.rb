# frozen_string_literal: true

# A release candidate's tag, exactly X.Y.Z-rc.N with N from 1; capture 1 is the version X.Y.Z.
# ci/gitlab/host-release.yml holds the looser pattern of a tag meant as one (ATOM_CI_RC_TAG).
RELEASE_BRANCH = "release/3" # The branch every candidate's commit is on.
VERSION = /(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)/
RC_TAG = /\A(#{VERSION})-rc\.[1-9]\d*\z/
STABLE_TAG = /\A#{VERSION}\z/ # A stable version's tag, exactly X.Y.Z.
# The page every refusal points to.
RELEASE_GUIDE = "https://github.com/gabrieletassoni/thecore_devcontainer/blob/release/3/workspace-guide/releasing/host-app-release.md"
