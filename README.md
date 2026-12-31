# rtl8822ce-freeze-fix

Fixes WiFi freezes on Linux laptops with a **Realtek RTL8822CE** card (`10ec:c822`, driver `rtw88_8822ce`), where the connection dies when the computer goes quiet.

**You may have this bug if:**

- WiFi stops working when you step away, the screen turns off, or you are only doing something light
- it stays fine during videos and downloads
- turning WiFi off and on again brings it back
- `journalctl -k` shows `failed to get tx report from firmware`, `firmware failed to report density after scan` or `firmware failed to leave lps state`

Check your card with `lspci -nn | grep c822`.

> **Tested on one laptop so far:** Lenovo V15 G4 IRU (83A1), Intel i5-13420H, Linux Mint 27, kernel 7.0.0-56-generic. If you try it elsewhere, please open an issue and say whether it helped.

> **Status:** the kernel fix has been [submitted to Linux](https://lore.kernel.org/linux-wireless/20261231124023.7090-1-abdelmalek.amirhassen@gmail.com/T/#u) (version 2, after a first review) and is waiting for a decision. Until it lands, this package does the same thing.

## Install

**Debian, Ubuntu, Linux Mint:** download the `.deb` from the [latest release](https://github.com/Jev1337/rtl8822ce-freeze-fix/releases/latest), then:

```sh
sudo apt install ./rtl8822ce-freeze-fix_1.0.0_all.deb
```

**Fedora, Arch, openSUSE and others with systemd** (the installer has only been run on Mint):

```sh
git clone https://github.com/Jev1337/rtl8822ce-freeze-fix.git
cd rtl8822ce-freeze-fix
sudo ./install.sh
```

This needs `setpci`, from the `pciutils` package. The fix starts right away and at every boot. No restart needed.

**Check it:** `sudo rtl8822ce-freeze-fix status` should say `Timeout: off (fixed)`, or that it is using the fallback (see Secure Boot).

**Remove it:** `sudo apt purge rtl8822ce-freeze-fix`, or `sudo ./install.sh uninstall`.

**Try it without installing** (lasts until you restart):

```sh
sudo setpci -d 10ec:c822 CAP_EXP+28.w=0010:0010
```

## Secure Boot

Secure Boot normally stops programs from changing PCI settings. The service then falls back to keeping the processor out of its slowest idle states. That also stopped the freezes in testing, but probably uses more power when idle. I have not measured how much.

You can choose the method in `/etc/default/rtl8822ce-freeze-fix`.

## What goes wrong

1. The computer goes idle and the platform enters its deepest idle state.
2. The card starts a DMA transfer that needs a read from system memory.
3. The answer does not arrive before the card's PCIe completion timeout, and the card gives up.
4. Its receive DMA engine never recovers. Nothing is received anymore: no data, no beacons, no firmware reports.
5. Linux eventually decides the access point is gone.

The fix sets **Completion Timeout Disable**, bit 4 of the PCIe Device Control 2 register, so the card waits for the answer. The kernel driver [already does this for the RTL8821CE](https://github.com/torvalds/linux/blob/master/drivers/net/wireless/realtek/rtw88/pci.c), but not for the RTL8822CE. Realtek's own [RTL8822CE driver](https://github.com/rtlwifi-linux/rtk_wifi_driver_rtl8822ce/blob/master/os_dep/linux/pci_intf.c) sets the same bit (config offset `0x98`, bit 4).

## Evidence

All rounds had the screen locked and off, with nothing else running. Fixed rounds lasted at least 60 seconds.

| Setup | Deepest processor idle state | Jams |
|---|---|---|
| No fix | allowed | **12 of 12 rounds, after 4 to 6 s** |
| Completion timeout disabled (`setpci`, this package, or the kernel patch) | allowed, in use 98 to 99% of the time | **0 of 5** |
| Slow idle states blocked (the fallback) | blocked | **0 of 10** |

Three of the 12 jams, the package round and both kernel patch rounds used the driver's default settings with WiFi power saving on.

The jam did not show up in every situation: one 30-second round with the screen off but unlocked, and one 90-second round with the screen on, stayed clean without the fix.

### Card registers

| Register | Healthy | Jammed | Meaning |
|---|---|---|---|
| `0x284` `REG_RXPKT_NUM` | `0x00020000` | `0x00080000` | bit 17 `RXDMA_IDLE` cleared, bit 19 `RXDMA_REQ` stuck |
| `0x2B0` `REG_RXPKTNUM` | `0` | `0x0f` to `0x62`, growing | frames waiting inside the card |
| `0x3B4` `RXBD_IDX_MPDUQ` | moves | frozen, e.g. `0x01290129` | receive ring index |
| `0x294` | `0x00005f00` | `0x00015f00` | bit 16, a firmware report request, stuck soon after |

Bit 18 (`RW_RELEASE`) of `0x284` stays clear, so this is not the firmware pausing reception on purpose.

### PCIe registers

| Register | Normal | With the fix |
|---|---|---|
| Device Control 2, `CAP_EXP+28` | `0x0400` | `0x0410` |
| AER Uncorrectable Error Status, `ECAP_AER+4`, cleared before each round | `0x00004000` after a jam (bit 14, Completion Timeout) | `0x00000000` |

The card reports that it does not support choosing a timeout range (`Completion Timeout: Not Supported, TimeoutDis+`), so the timeout can be turned off but not made longer.

### Processor idle states on the test laptop

| State | Wake-up time | Jams |
|---|---|---|
| `C2_ACPI` (`MWAIT 0x21`) | 127 us | no |
| `C3_ACPI` (`MWAIT 0x60`) | 1048 us | yes |

### What did not fix it

- `disable_aspm=Y`. The freezes continued. In this driver the option only stops the driver from touching the card's link power switches, and leaves them as they are.
- Turning off ASPM on both ends of the link
- `disable_lps_deep=Y`, WiFi power saving off, `disable_msi=Y`
- 2.4 GHz or 5 GHz, WPA2 or WPA3, Bluetooth detached
- Steady light traffic (one ping every 2 seconds)

Tools that poll the card or keep the processor busy can hide the bug. An early logger that read the card's registers 50 times a second made it vanish for hours.

### Not known

- Why the read takes too long on this laptop, and how long the card really waits
- Which other laptops are affected
- Whether the card's firmware could avoid the jam. Nothing in the firmware was found to explain it.

## Reproduce it

This only reads from the card. It needs Secure Boot off.

```sh
sudo systemctl stop rtl8822ce-freeze-fix
sudo rtl8822ce-freeze-check --seconds 60    # lock the screen, turn it off, hands off
sudo systemctl start rtl8822ce-freeze-fix
```

If it reports a jam, turn WiFi off and on again.

## Kernel patch

[`kernel/`](kernel/) has the driver change, tested on 7.0.0-56-generic. [Version 2](https://lore.kernel.org/linux-wireless/20261231124023.7090-1-abdelmalek.amirhassen@gmail.com/T/#u) was sent to the linux-wireless mailing list on 31 December 2026 and is waiting for a decision. It follows the review of [version 1](https://lore.kernel.org/linux-wireless/20261229143606.30022-1-abdelmalek.amirhassen@gmail.com/T/#u), where the driver's maintainer at Realtek [noted](https://lore.kernel.org/linux-wireless/1433eed1441741b9a3840af0783ff988@realtek.com/) that Realtek's own driver sets this bit unconditionally. Once a fix is in the kernel, this package is no longer needed.

## License

[MIT](LICENSE). The kernel patch follows the license of the driver it changes (GPL-2.0 OR BSD-3-Clause).

Investigated and written with help from Claude, an AI assistant.
