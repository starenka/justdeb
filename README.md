# justdeb: upstream APT mirror

Latest upstream `uv`, `bun`, `lazygit`, `lazydocker`, `lazyjira`, `just`, `mitmproxy`, `ruff`, `deno`, `prek`, `nicotine+` as `.deb` (amd64, arm64), plus GNU Emacs compiled from source (amd64 only), rebuilt daily and served from GitHub Pages. Binaries are static, so any Debian release works (`nicotine` is upstream's own `arch: all` package and pulls GTK from Debian).

## Setup (once)
1. `gpg --quick-gen-key "APT mirror" default default never` (no passphrase)
2. Add repo secret `GPG_PRIVATE_KEY` = output of `gpg --armor --export-secret-keys "APT mirror"`
3. Settings → Pages → Source: **GitHub Actions**
4. Run the `publish-apt` workflow.

## CI security
Pull requests and `publish-apt` run Bash syntax checks and ShellCheck on `scripts/*.sh`. [zizmor](https://docs.zizmor.sh/) checks GitHub Actions workflows offline and enforces full commit SHAs for external actions and reusable workflows. Findings appear as annotations in GitHub Actions. These read-only checks must pass before publishing starts.

The build runner uploads only the `.deb` files. A separate runner downloads that run's artifact by ID and uses `GPG_PRIVATE_KEY` only in the signing step. Only the deployment job has Pages write access. The APT signature authenticates the mirror's index, not upstream releases: the binary packages rely on HTTPS, while the stable Emacs build also verifies the source signature against the GNU keyring downloaded from the same server.

## Client
```
sudo mkdir -p /etc/apt/keyrings
curl -fsSL https://starenka.github.io/justdeb/key.gpg | sudo gpg --dearmor -o /etc/apt/keyrings/sta-justdeb.gpg
echo "deb [signed-by=/etc/apt/keyrings/sta-justdeb.gpg] https://starenka.github.io/justdeb stable main" | sudo tee /etc/apt/sources.list.d/sta-justdeb.list
sudo apt update && sudo apt install uv bun lazygit lazydocker lazyjira just mitmproxy ruff deno prek nicotine emacs-lucid
```

Pin the mirrored tools to this repo, so Debian's own (older, or higher-sorting) packages never replace them:
```
sudo tee /etc/apt/preferences.d/sta-justdeb <<'EOF'
Package: uv bun lazygit lazydocker lazyjira just ruff deno prek nicotine emacs-lucid
Pin: release o=sta-justdeb
Pin-Priority: 900
EOF
```
Add `mitmproxy` to the `Package:` line if you want those pinned too.

### Emacs
`emacs-lucid` is the latest GNU Emacs release (Lucid toolkit, X11, native-compiled), built from the source tarball. It has the same name as Debian's package, so the pin above makes it win. It installs under `/opt/emacs-lucid` and registers `emacs`/`emacsclient` with `update-alternatives` (switch with `sudo update-alternatives --config emacs`). The binary is also on the path as `emacs-lucid`. Like Debian's `emacs-common`, it ships the systemd user unit (`systemctl --user enable --now emacs.service`), the `Emacs`/`Emacs (Client)` launchers and icons under `/usr`. Built on Debian testing, so they need testing (after a library soname transition there, bump `COMPILE_REV` in `scripts/emacs-compile.sh` and `DEB_REVISION` in `scripts/build-emacs.sh`). Compilation is `scripts/emacs-compile.sh`; CI caches its staged output per version, and `scripts/build-emacs.sh` packages it into the deb on every run, so packaging changes don't recompile. The script can also build a git-master snapshot (`just emacs trunk`, package `emacs-trunk`); that is not published.

Only the latest version of each tool is kept. To add a tool, add a block in `scripts/build-debs.sh`.
