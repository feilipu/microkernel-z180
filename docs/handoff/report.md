# Burn report

Fill every line. Leave a field as `not-run` when you did not do that step. Copy banner bytes from the terminal.

```
commit:
file-sha256:
rebuilt: yes / no
bench-clock: GO / NO-GO
oscillator:
cpu-marking:
programmer:
device-profile:
chip-id:
verify: OK / FAIL
verify-address:
readback-cmp: OK / FAIL / not-run
banner-1:
banner-2:
iter:
quiet-after-banner: yes / no
math-line: yes / no
led:
fallback: none / two-wait
fallback-sha256:
fallback-banner-1:
fallback-banner-2:
host-boot-smoke:
host-boot-loader:
host-kernel-switch:
host-kernel-interrupt:
host-kernel-tick:
host-io-console:
host-io-personality:
host-storage-disk:
host-storage-system:
host-consoles-bank-switch:
failures:
```

`banner-1` and `banner-2` are the two lines from offset 0, the smoke image. A pass is a readable banner, `CBAR=F0 CBR=F0 BBR=00 I=FF IL=E0`, `FREE=3911`, `LED=1`, `OVRN=0`, and `RX` at or above 64, then a quiet terminal. Write down `ITER` and `HZ`. `HZ` is a host diagnostic (`docs/bench/first-burn.md:48`). `iter` is the eight hex digits from `ITER=`. Host lines are the success line and the cycle line when you ran that proof. `failures` is empty on a pass.
