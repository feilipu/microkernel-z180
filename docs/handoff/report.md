# Session report

Fill every line. Leave a field as `not-run` when you did not do that step. Silicon results go in `docs/bench/board-test.md`.

```
commit:
rebuilt: yes / no
bench-clock: GO / NO-GO
oscillator:
cpu-marking:
host-boot-loader:
host-kernel-switch:
host-kernel-interrupt:
host-kernel-tick:
host-io-console:
host-io-personality:
host-storage-disk:
host-storage-system:
host-consoles-bank-switch:
host-consoles-roam:
failures:
```

Host lines are the success line and the cycle line when you ran that proof. `failures` is empty when every host line you ran is the success line for that case.
