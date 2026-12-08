# Ordered host-proof case manifest.
#
# Each entry maps a case slug to its test directory and expected success line:
#   boot-loader          -> tests/boot/loader           (PASS)
#   kernel-switch        -> tests/kernel/switch         (PASS)
#   kernel-interrupt     -> tests/kernel/interrupt      (PASS)
#   kernel-tick          -> tests/kernel/tick           (PASS)
#   io-console           -> tests/io/console            (PASS)
#   io-personality       -> tests/io/personality        (PASS)
#   storage-disk         -> tests/storage/disk          (MINIFAT_READ_OK)
#   storage-system       -> tests/storage/system        (INC9_OK)
#   consoles-bank-switch -> tests/consoles/bank-switch  (BANK_SWITCH_OK)
#   consoles-roam        -> tests/consoles/roam         (ROAM_OK)
#   storage-product      -> tests/storage/product       (product DIR PASS)
#   storage-lifecycle    -> tests/storage/lifecycle     (lifecycle PASS)
#   boot-rom             -> tests/boot/rom              (PASS)

CASES := \
	boot-loader \
	kernel-switch \
	kernel-interrupt \
	kernel-tick \
	io-console \
	io-personality \
	storage-disk \
	storage-system \
	consoles-bank-switch \
	consoles-roam \
	storage-product \
	storage-lifecycle \
	boot-rom

CASE_DIR_boot-loader          := tests/boot/loader
CASE_DIR_kernel-switch        := tests/kernel/switch
CASE_DIR_kernel-interrupt     := tests/kernel/interrupt
CASE_DIR_kernel-tick          := tests/kernel/tick
CASE_DIR_io-console           := tests/io/console
CASE_DIR_io-personality       := tests/io/personality
CASE_DIR_storage-disk         := tests/storage/disk
CASE_DIR_storage-system       := tests/storage/system
CASE_DIR_consoles-bank-switch := tests/consoles/bank-switch
CASE_DIR_consoles-roam        := tests/consoles/roam
CASE_DIR_storage-product      := tests/storage/product
CASE_DIR_storage-lifecycle    := tests/storage/lifecycle
CASE_DIR_boot-rom             := tests/boot/rom

CASE_PASS_boot-loader          := PASS
CASE_PASS_kernel-switch        := PASS
CASE_PASS_kernel-interrupt     := PASS
CASE_PASS_kernel-tick          := PASS
CASE_PASS_io-console           := PASS
CASE_PASS_io-personality       := PASS
CASE_PASS_storage-disk         := MINIFAT_READ_OK
CASE_PASS_storage-system       := INC9_OK
CASE_PASS_consoles-bank-switch := BANK_SWITCH_OK
CASE_PASS_consoles-roam        := ROAM_OK
CASE_PASS_storage-product      := product DIR PASS
CASE_PASS_storage-lifecycle    := lifecycle PASS
CASE_PASS_boot-rom             := PASS
