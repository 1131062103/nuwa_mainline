# uefi-dev kernel patches

Applied after `kernel/patches/`, only on the uefi-dev scheme.

| Patch | Purpose |
| --- | --- |
| `0001-nuwa-console-topdown.patch` | EFI earlycon starts at the top and scrolls only within the visible 2000 px; fbcon clamps its rows to 2000 px while fb0 stays 1440x3200 |
