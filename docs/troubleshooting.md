# Troubleshooting

## Table of Contents

- [Linux](#linux)
  - [Fonts showing up as rectangles](#linux-fonts-rectangle)
  - [Text and/or the entire interface not appearing](#linux-rendering-glitches)
  - [Global menu workaround for KDE](#linux-kde-global-menu)
  - [Flatpak most common issues](#linux-flatpak-most-common-issues)
  - [Remote SSH doesn't work](#linux-remote-ssh)
- [macOS](#macos)
  - [App can't be opened because Apple cannot check it for malicious software](#macos-unidentified-developer)
  - ["VSCodium.app" is damaged and can't be opened. You should move it to the Bin](#macos-quarantine)
  - [App installs but doesn't open on Intel Mac](#macos-intel-not-opening)


## <a id="linux"></a>Linux

#### <a id="linux-fonts-rectangle"></a>*Fonts showing up as rectangles*

The following command should help:

```
rm -rf ~/.cache/fontconfig
rm -rf ~/snap/codium/common/.cache
fc-cache -r
```

#### <a id="linux-rendering-glitches"></a>*Text and/or the entire interface not appearing*

You have likely encountered [a bug in Chromium and Electron](microsoft/vscode#190437) when compiling Mesa shaders, which has affected all Visual Studio Code and VSCodium versions for Linux distributions since 1.82.  The current workaround (see microsoft/vscode#190437) is to delete the GPU cache as follows:

```bash
rm -rf ~/.config/VSCodium/GPUCache
```

#### <a id="linux-kde-global-menu"></a>*Global menu workaround for KDE*

Install these packages on Fedora:

* libdbusmenu-devel
* dbus-glib-devel
* libdbusmenu

On Ubuntu this package is called `libdbusmenu-glib4`.

Credits: [Gerson](https://gitlab.com/paulcarroty/vscodium-deb-rpm-repo/-/issues/91)

#### <a id="linux-flatpak-most-common-issues"></a>*Flatpak most common issues*

- blurry screen with HiDPI on wayland run:
  ```bash
  flatpak override --user --nosocket=wayland com.vscodium.codium
  ```
- To execute commands on the host system, run inside the sandbox
  ```bash
  flatpak-spawn --host <COMMAND>
  # or
  host-spawn <COMMAND>
  ```
- Where is my X extension? AKA modify product.json
  TL;DR: use https://open-vsx.org/extension/zokugun/vsix-manager

- SDKs
  see [this](https://github.com/flathub/com.vscodium.codium?tab=readme-ov-file#sdks)

- If you have any other problems with the flatpak package try to look on the [FAQ](https://github.com/flathub/com.vscodium.codium?tab=readme-ov-file#faq) maybe the solution is already there or open an [issue](https://github.com/flathub/com.vscodium.codium/issues).

##### <a id="linux-remote-ssh"></a>*Remote SSH doesn't work*

CortexIDE ships the built-in Open Remote - SSH extension. The client downloads the remote server from a user-set `remote.SSH.serverDownloadUrlTemplate`, then `product.json`, then the built-in default:

```
https://github.com/OpenCortexIDE/cortexide-binaries/releases/download/<version>/cortexide-reh-<os>-<arch>-<version>.tar.gz
```

Linux Remote SSH needs the matching `cortexide-reh-linux-<arch>-<version>.tar.gz` asset on that release. If the asset is missing, the remote install fails with 404 even when the desktop Linux build succeeded.

The product version must stay intact. `1.99.30.0.2` must not be rewritten to `1.99.30..2`. The packaged app must also contain `serverDownloadUrlTemplate` and the real Open Remote - SSH extension, not the stub `dist/extension.js`.

On the server, in the `sshd` config, `AllowTcpForwarding` needs to be set to `yes`.

It might require additional dependencies due to the OS/distro (alpine).

## <a id="macos"></a>macOS

Since the App is signed with a self-signed certificate, on the first launch, you might see the following messages:

#### <a id="macos-unidentified-developer"></a>*App can't be opened because Apple cannot check it for malicious software*

You can right-click the App and choose `Open`.

#### <a id="macos-quarantine"></a>*"VSCodium.app" is damaged and can't be opened. You should move it to the Bin.*

The following command will remove the quarantine attribute.

```
xattr -r -d com.apple.quarantine /Applications/VSCodium.app
```

#### <a id="macos-intel-not-opening"></a>*App installs but doesn't open on Intel Mac*

If the app installs successfully but doesn't open on Intel Mac (x64), try the following troubleshooting steps:

1. **Remove quarantine attribute** (if downloaded from the internet):
   ```bash
   xattr -r -d com.apple.quarantine /Applications/CortexIDE.app
   ```

2. **Verify code signing**:
   ```bash
   codesign -dv --verbose=4 /Applications/CortexIDE.app
   ```
   Look for errors or warnings about invalid signatures.

3. **Check notarization status**:
   ```bash
   spctl --assess --verbose /Applications/CortexIDE.app
   ```
   If notarization failed, you may need to check the build logs.

4. **Verify architecture**:
   ```bash
   file /Applications/CortexIDE.app/Contents/MacOS/CortexIDE
   ```
   Should show `x86_64` for Intel Macs. If it shows `arm64`, you have the wrong build.

5. **Check Console logs**:
   - Open Console.app
   - Filter for "CortexIDE" or the app's process name
   - Look for crash reports or error messages

6. **Try launching from Terminal**:
   ```bash
   /Applications/CortexIDE.app/Contents/MacOS/CortexIDE
   ```
   This will show any error messages that might be hidden when launching from Finder.

7. **Check entitlements**:
   ```bash
   codesign -d --entitlements :- /Applications/CortexIDE.app
   ```
   Verify that required entitlements are present.

8. **If the app crashes immediately**, check for crash reports:
   ```bash
   ls -la ~/Library/Logs/DiagnosticReports/ | grep CortexIDE
   ```

9. **For Gatekeeper issues**, you may need to allow the app in System Settings:
   - System Settings → Privacy & Security → Scroll to "Security"
   - If the app is blocked, click "Allow Anyway"

10. **If using Rosetta 2** (running Intel app on Apple Silicon), ensure Rosetta 2 is installed:
    ```bash
    softwareupdate --install-rosetta
    ```
