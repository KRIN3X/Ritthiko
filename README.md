# Ritthiko!

Italian board game Risiko, rebuilt as a web-based multiplayer game with the Godot Engine.

## Prerequisites

- [Godot 4.4](https://godotengine.org/download) (GL Compatibility renderer)
- [Git](https://git-scm.com/)
- [Git LFS](https://git-lfs.com/) (required for large audio assets)
- [Node.js 20+](https://nodejs.org/) (only if you deploy Firebase Cloud Functions)

## Clone the repository

```bash
git clone git@github.com:KRIN3X/Ritthiko.git
cd Ritthiko
git lfs install
git lfs pull
```

If you already cloned without LFS, run `git lfs pull` to download `Resources/Sounds/war_ambiance.wav` and any other LFS-tracked files.

### Windows notes

If `git add` fails on long filenames, enable long paths in this repo:

```bash
git config core.longpaths true
```

If SSH push/pull fails with Git for Windows but `ssh -T git@github.com` works, point Git at Windows OpenSSH:

```bash
git config core.sshCommand "C:/Windows/System32/OpenSSH/ssh.exe"
```

## Open the project in Godot

1. Launch Godot 4.4.
2. Click **Import** and select `project.godot`.
3. Open the project. Godot will import assets on first launch (this creates the local `.godot/` folder, which is not committed).

The main scene is `Scenes/Main Scene.tscn`.

## Run locally

Press **F5** (or **Project → Run Project**) to play in the editor.

Multiplayer uses WebRTC for game traffic and Firebase Realtime Database for signaling. The project is already configured to use the shared signaling database in `Scripts/NetworkManager.gd`. No extra local server is required for basic testing against that backend.

## Optional: Firebase Cloud Functions

The `functions/` folder contains a scheduled cleanup job that deletes closed lobby rooms 5 minutes after the host leaves. See [`functions/README.md`](functions/README.md) for full details.

Quick setup:

```bash
npm install -g firebase-tools
firebase login
cd functions
npm install
cd ..
firebase deploy --only functions
```

Requirements:

- Firebase project on the **Blaze** plan (billing required for scheduled functions)
- Firebase CLI authenticated with access to the `ritthiko-signaling` project

## Optional environment variables

These are only needed if you override networking defaults (for example, when hosting your own TURN server):

| Variable | Purpose |
|----------|---------|
| `RITTHIKO_TURN_PASSWORD` | TURN relay password (avoids hardcoding it in exports) |
| `RITTHIKO_ICE_CONFIG_JSON` | Full WebRTC ICE config as JSON |

## Export

Export presets are defined in `export_presets.cfg`:

- **Web** — exports to `../EXPORTS/Ritthiko_web/index.html`
- **Android** — requires Android export templates and SDK setup in Godot

For web exports, the WebRTC GDExtension in `addons/webrtc/` is included for native desktop/mobile builds. Web builds use the browser's built-in WebRTC.

Pre-built web artifacts (`Ritthiko.js`, `Ritthiko.wasm`, `Ritthiko.pck`, etc.) are in the repo root for reference or deployment.

## Project structure

| Path | Description |
|------|-------------|
| `Scenes/` | Main scene and UI prefabs |
| `Scripts/` | Game logic, networking, AI opponent |
| `Resources/` | Images, sounds, themes |
| `addons/webrtc/` | WebRTC GDExtension for native platforms |
| `addons/gdfxr/` | Procedural sound effect editor |
| `i18n/` | English and Italian translations |
| `functions/` | Firebase room cleanup Cloud Function |
| `docs/network-flow.md` | Detailed multiplayer flow documentation |

## Further reading

- [Networking flow](docs/network-flow.md) — host/join sequence, signaling message types, WebRTC setup
- [Firebase functions](functions/README.md) — room cleanup deployment
