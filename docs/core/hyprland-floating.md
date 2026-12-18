# Hyprland Floating Mode RC

HakuSpace defaults to Tiling. Floating is an opt-in session action in either shell backend. Hikai exposes it under **Settings → Power & Session → Window Management**. Classic exposes **Window Mode** under the HakuMenu **Settings** tab. The CLI and both interfaces report the effective mode after verifying the compositor. A requested mode may differ from the effective mode after recovery.

## Prepare the qualified plugin

Use the qualified Omarchy titlebars `v0.7.4` build from revision `7e901cb8f3e9b5c04fac26ffc36a93f209307521`. The RC expects the following exact inputs.

| Input | Qualified value |
| --- | --- |
| Hyprland | `0.57.2-4`, commit `11cbc6c577b84ffb1edf4df3fc5b6128c3ae6947` |
| ABI | `11cbc6c577b84ffb1edf4df3fc5b6128c3ae6947_aq_0.16_hu_0.14_hg_0.8_hc_0.1_hlg_0.6` |
| Compiler | GCC `16.2.1 20260810` |
| Source archive SHA-256 | `01d9f2800bcf37adc095f799b828b4bbbd1624a320a89adc2cc8deb296b08dd2` |
| Plugin binary SHA-256 | `d2cbc37e0e0c4d0deba1580b373acfd94903a8f54e9d176f5b133093d480ed02` |

From the target Hyprland session, point the controller to the verified local artifact.

```bash
sha256sum /path/to/titlebars.so
hyprland_mode_ctl.sh prepare --artifact /path/to/titlebars.so
hyprland_mode_ctl.sh check
hyprland_mode_ctl.sh set floating
hyprland_mode_ctl.sh status
```

Preparation does not load the plugin. A new login reconciles a previous transaction and stays in Tiling until the user selects Floating. Keep the artifact outside directories replaced by HakuSpace deployments. The installer and Settings do not obtain or update the plugin. Re-qualify before proceeding if the artifact, source, supported compositor ABI, or toolchain changes.

## Recovery

`hyprland_mode_ctl.sh status` reports requested and effective modes, readiness, and progress. If Floating is unverified, use **Recover** in Settings or run `hyprland_mode_ctl.sh recover` in the same Hyprland session. The controller restores managed minimized windows to their original workspaces before retile and unload. If observation was interrupted and ownership is ambiguous, tile the window identified by the controller and retry. If it reports an unowned plugin or a different live session, preserve that plugin and use the session named by the owning journal.

Minimize applies to ordinary floating windows owned by the controller. Restore a maximized window before minimizing it. If the original monitor is missing at restore, the controller prioritizes returning the window to its workspace and reports degraded geometry. Existing extra window rules and exceptions retain their behavior. Multi-output hotplug and the full range of third-party applications remain outside this RC's qualification.

## Install, update, and roll back

Qualify the RC in a disposable HOME using the repository's normal copy or symlink deployment. Run `./doctor.sh` from the exact candidate source after installation or update to verify deployment and Settings attestation. Start with Tiling and verify both shell backends before preparing the plugin. Retain the exact source archive and a full pre-RC backup of managed home destinations, including links, core executables and attestation receipts. Preserve the baseline source to which backed-up links point. A normal incremental updater backup may omit unchanged files and previous deep-symlink targets.

For copy mode, use the RC's `rollback.sh` while the current Hyprland session is still available to restore any managed minimized windows. For deep symlinks, run the RC's rollback before moving the active source, switching the release ref, or replacing symlinks. The pre-RC rollback script predates the lifecycle guard. To update a live deep-symlink installation, first select Tiling, verify that the controller has released its plugin, and close the session before switching the underlying source.

When a managed session is live, run rollback from that exact Hyprland session. A call from another compositor or TTY stops before touching managed files. Successful rollback restores managed windows, unloads the owned plugin, invalidates the prepared manifest, and then restores files from the selected backup. A failed or interrupted file restoration leaves a persistent fence. Resolve the reported problem and retry rollback from the RC source. A release update or application restart does not lift the fence.

After a successful rollback, reinstall the RC, verify the deployed source and attestation with `./doctor.sh`, and re-arm explicitly from Hyprland if you want to enable Floating again.

```bash
hyprland_mode_ctl.sh prepare --rearm --artifact /path/to/titlebars.so
hyprland_mode_ctl.sh check
```

Re-arming validates the installed core registration, live ABI, and exact artifact, then clears the completed fence. It leaves the effective mode in Tiling. Select Floating separately.
