import Quickshell
import "ipc" as Ipc

Ipc.SettingsMutationOwner {
    legacyFixture: true
    workerPath: Quickshell.env("HOME") + "/.local/state/hakuspace/settings-mutation-fixture/controller.py"
    workerDigest: Quickshell.env("HAKUSPACE_S22_WORKER_DIGEST") || ""
    fixtureGrantDelay: Math.min(5000, Math.max(0, Number(Quickshell.env("HAKUSPACE_S22_GRANT_DELAY_MS")) || 0))
}
