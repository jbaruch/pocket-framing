# Pocket Framing

Pocket Framing saves one pan, tilt, and zoom setting for a DJI Osmo Pocket 4P and restores it when the camera appears in USB Webcam mode. It runs locally on Apple Silicon macOS 26 and reads the camera’s USB Video Class controls. It can run alongside a video preview or conferencing app.

## Set your framing

1. Connect the 4P in Webcam mode. Mount the camera where you plan to use it.
2. Set pan, tilt, and zoom on the camera. Once the shot settles, click **Save Current Framing**.
3. Close the window. Pocket Framing stays in the menu bar and watches for the camera. The next time you connect it in Webcam mode, it restores the saved framing about ten seconds later, once macOS has finished setting up the camera.

Open the viewfinder menu or reopen the app in Finder to replace the preset or use **Restore Now**. The watcher also starts at login and checks for an already-connected camera. After a successful restore, you can adjust the framing freely until the next connection. **Quit Pocket Framing** stops the watcher until you reopen it or sign in again.

To see what the app did and when, run `log show --last 1h --predicate 'subsystem == "local.pocket-framing"'`.

The preset is stored in `~/Library/Application Support/Pocket Framing/framing.json`. Pan and tilt are absolute gimbal coordinates, so the saved shot assumes the same mounting position. Restore checks the camera’s reported position within one degree per axis and 0.02× zoom.

## Build and install

With the Xcode Command Line Tools and Homebrew libusb installed, run `./install.sh`. It builds the app, installs it at `~/Applications/Pocket Framing.app`, and registers the per-user launch agent. Run `./build.sh` for a local build only.

The app uses libusb 1.0 under LGPL-2.1-or-later. The build script links the local Homebrew static library. The project uses the standard UVC Camera Terminal absolute pan/tilt and absolute zoom controls.

## License

Pocket Framing is available under the [MIT License](LICENSE).
