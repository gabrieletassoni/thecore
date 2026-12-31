# frozen_string_literal: true

# A release candidate's tag, exactly X.Y.Z-rc.N with N from 1; capture 1 is the version X.Y.Z.
# ci/gitlab/host-release.yml holds the looser pattern of a tag meant as one (ATOM_CI_RC_TAG).
RC_TAG = /\A((?:0|[1-9]\d*)\.(?:0|[1-9]\d*)\.(?:0|[1-9]\d*))-rc\.[1-9]\d*\z/
