# psmfd Copilot marketplace

A dedicated public marketplace for psmfd's Copilot plugins and extensions.
Each package has its own version, immutable source commit, and release lifecycle.
Only generated distribution files are published here.

## Install

Framework 1.2.1 marketplace installation was checked on macOS arm64 with
Copilot CLI 1.0.122: installed bytes, fresh-session core/reference delivery,
scoped reads, positive and negative guard controls, direct-install migration,
updates and rollback passed. This does not certify every framework behavior on
that CLI. VS Code uses the separate procedure below.

```bash
copilot plugin marketplace add psmfd/copilot-marketplace
copilot plugin install agent-framework-copilot@psmfd-copilot
copilot plugin list
```

The framework requires Bash 3.2+, Git, jq, Python 3.8+, and an authenticated
GitHub CLI for its identity guard. Its previous direct-install qualification was
macOS arm64, CLI 1.0.114 and VS Code 1.147.0 (bundled runtime 1.0.111-0).
Other operating systems remain unqualified. Restart with a fresh session after
installation or a lifecycle change. Check the installed version and active guards.

Before migrating, disable/uninstall the direct registration. For legacy copies,
use the source framework's `setup.sh --migrate-to-plugin` procedure and saved
rollback state. Do not activate duplicate framework installations.

## VS Code

Use a **Copilot** session with agent plugins enabled, completing sign-in or
model-provider setup when prompted. Run
**Chat: Add Plugin Marketplace**, enter `psmfd/copilot-marketplace`, select
`psmfd-copilot`, choose **Browse**, and install `agent-framework-copilot`.
Then start a fresh session. **Chat: Open Customizations → Plugins** shows the
installed version, enablement and removal controls.

Marketplace installation, core/reference delivery, guard controls, qualified
read-only delegation, disable/re-enable and removal were checked on macOS arm64
with VS Code **1.147.0** and bundled Copilot runtime **1.0.111-0**.

For this build, **Chat: Update Plugins** can report “up to date” for a different
plugin inventory. To change versions, use **Chat: Manage Plugin Marketplaces →
psmfd-copilot → Refresh Marketplace**, confirm refresh succeeds, then uninstall
and reinstall the framework through the same Copilot Customizations interface.
Verify its version and start a fresh session. This is a reinstall procedure,
not a verified in-place update. Retire any directory registration before
migration so only one framework package is active. An extracted-directory
installation remains an alternative for the qualified editor build.

## Update and removal

```bash
copilot plugin marketplace update psmfd-copilot
copilot plugin update agent-framework-copilot
copilot plugin disable agent-framework-copilot
copilot plugin enable agent-framework-copilot
copilot plugin uninstall agent-framework-copilot
copilot plugin marketplace remove psmfd-copilot
```

Catalog refresh and installed-package update are separate operations. Uninstall
other packages from this marketplace before removing its registration. If a
fetch fails, retain the current installation and retry after checking network
access. Do not manually delete caches as a recovery step.

## Release and rollback

Maintainers review generated payloads, run secret scanning and package checks,
commit the package first, then promote its full commit SHA in
`.github/plugin/marketplace.json`. Run `python3 validate.py` before publication.
Keep payload commits reachable. Never force-push or delete released revisions.
Rollback restores both the previous package tree and its catalog pin in new
commits; test refresh/update and fresh-session activation before recommending it.
Installation of arbitrary historical versions is not assumed.

To add a package, use a distinct `plugins/<name>/` directory and catalog name.
Update only that entry's version and pin. Preserve other entries and verify all
packages with `validate.py`. Package names and the `psmfd-copilot` marketplace
name are stable identifiers.

This catalog distributes Copilot agent plugins. It does not establish support
for arbitrary VS Code extensions or untested editor/remote environments.
