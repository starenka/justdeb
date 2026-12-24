# justdeb: an APT mirror for upstream releases

I use this repo to install the latest upstream releases with `apt`. GitHub Actions checks for updates daily and publishes only the latest version of each package to GitHub Pages.

**I use `emacs-lucid`, so that's the Emacs build I publish.** It's native-compiled from source for X11 on Debian testing (amd64 only). Prefer GTK or Wayland? See [Other Emacs toolkits](#other-emacs-toolkits).

The mirror also packages `uv`, `bun`, `lazygit`, `lazydocker`, `lazyjira`, `just`, `mitmproxy`, `ruff`, `deno` and `prek` for amd64 and arm64. Nicotine+ ships its own architecture-independent `nicotine` package, which pulls GTK from Debian.

## Client

Add the mirror and scope its signing key to this APT source:

```sh
sudo mkdir -p /etc/apt/keyrings
curl -fsSL https://starenka.github.io/justdeb/key.gpg | sudo gpg --dearmor -o /etc/apt/keyrings/sta-justdeb.gpg
echo "deb [signed-by=/etc/apt/keyrings/sta-justdeb.gpg] https://starenka.github.io/justdeb stable main" | sudo tee /etc/apt/sources.list.d/sta-justdeb.list
sudo apt update
```

To prefer the mirror over Debian for packages with the same name, set an APT pin before installing. Add `mitmproxy` to the `Package:` line if you want to pin it too.

```sh
sudo tee /etc/apt/preferences.d/sta-justdeb <<'EOF'
Package: uv bun lazygit lazydocker lazyjira just ruff deno prek nicotine emacs-lucid
Pin: release o=sta-justdeb
Pin-Priority: 900
EOF
```

Install the tools you want, for example:

```sh
sudo apt install uv bun lazygit lazydocker lazyjira just mitmproxy ruff deno prek nicotine
```

## Emacs

On **Debian testing, amd64**, install the latest stable GNU Emacs release with `sudo apt install emacs-lucid`. Debian has a package with the same name, so use the [APT pin above](#client) to prefer this build.

The package installs under `/opt/emacs-lucid`. Run `emacs-lucid` directly or select it as the default `emacs` and `emacsclient` with `sudo update-alternatives --config emacs`. It also ships desktop launchers, icons and a systemd user service (`systemctl --user enable --now emacs.service`).

To build locally with Docker, run `just emacs stable` for the release or `just emacs trunk` for a snapshot of upstream `master`. Both use Lucid and write a `.deb` to `out/`. I don't publish `emacs-trunk`.

### Other Emacs toolkits

In [`scripts/emacs-compile.sh`](scripts/emacs-compile.sh), replace `--with-x --with-x-toolkit=lucid` with `--with-x --with-x-toolkit=gtk3` for **GTK 3 on X11**, or with `--with-pgtk` for **native Wayland**. Both need `libgtk-3-dev` in the build container.

Use a fresh build cache, e.g. `STAGE_CACHE=.cache/emacs/gtk3 just emacs stable`, so you don't repackage a cached Lucid build. The flags change the toolkit, not the `emacs-lucid` package name or description.

## Make your own clone

Fork [starenka/justdeb](https://github.com/starenka/justdeb) on GitHub and clone **your fork**. The examples below use `alice/justdeb` and `alice-justdeb` as the fork and APT origin. Substitute your own names.

```sh
git clone https://github.com/alice/justdeb.git
cd justdeb
```

Before publishing, change these settings in your copy:

- In `scripts/check-versions.sh`, replace `https://starenka.github.io/justdeb` with `https://alice.github.io/justdeb`. Otherwise the daily job checks this mirror instead of yours.
- In `conf/distributions`, set `Origin` and `Label` to `alice-justdeb`. Keep `Codename: stable` and `SignWith: yes`.
- Set your maintainer name and email in `scripts/build-debs.sh` and the `MAINTAINER` entry in `.github/workflows/publish.yml`.

Generate a **dedicated signing key** locally. The workflow signs unattended, so this key has no passphrase.

```sh
gpg --batch --passphrase '' --quick-gen-key "Alice APT mirror" default default never
gpg --fingerprint "Alice APT mirror"
```

Sign in to the [GitHub CLI](https://cli.github.com/) and replace `FINGERPRINT` with the new key's full fingerprint (without spaces). This sends only that private key to your fork's Actions secret. Never commit it.

```sh
gpg --armor --export-secret-keys FINGERPRINT | gh secret set GPG_PRIVATE_KEY --repo alice/justdeb
```

In your fork, enable workflows under **Actions** and choose **Settings → Pages → Source → GitHub Actions**. Push your changes to `main` to publish, or select **Actions → publish-apt → Run workflow**. If scheduled workflows are disabled on the fork, enable the schedule for `publish-apt` too.

After deployment, compare the published key's fingerprint with the local one above:

```sh
curl -fsSL https://alice.github.io/justdeb/key.gpg | gpg --show-keys --fingerprint
```

If they match, follow the [client instructions](#client), replacing `https://starenka.github.io/justdeb` with your Pages URL and `sta-justdeb` with `alice-justdeb` in the filenames and APT pin. If you use `scripts/client-setup.sh`, make the same substitutions there first.

## How publishing works

Pull requests and `publish-apt` run Bash syntax checks and ShellCheck on `scripts/*.sh`. [zizmor](https://docs.zizmor.sh/) checks GitHub Actions workflows offline and enforces full commit SHAs for external actions and reusable workflows. Findings appear as annotations in GitHub Actions. These read-only checks must pass before publishing starts.

To add a tool, add a block in [`scripts/build-debs.sh`](scripts/build-debs.sh). Emacs builds separately: CI caches the compiled tree by upstream version and the contents of `scripts/emacs-compile.sh`. Changes to [`scripts/build-emacs.sh`](scripts/build-emacs.sh) only repackage it. If a library changes its soname in Debian testing, bump `COMPILE_REV` in the compile script and `DEB_REVISION` in the packaging script.

The build runner uploads only the `.deb` files. A separate runner downloads that run's artifact by ID and uses `GPG_PRIVATE_KEY` only in the signing step. Only the deployment job has Pages write access.

The APT signature authenticates the mirror's index, not upstream releases. The binary packages rely on HTTPS, while the stable Emacs build also verifies the source signature against the GNU keyring downloaded from the same server.
