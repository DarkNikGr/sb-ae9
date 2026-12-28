# Upstream patch series

These patches are the upstream-shaped version of the AE-9 work, based on
the current **sound.git `for-next`** branch (Linux v7.2 plus the later
ca0132 changes, including the AE-5 LED strip work).  Apply them in order:

1. `0001-ALSA-hda-flush-posted-writes-around-the-command-ring.patch`
   — generic HDA-core posted-write flush.  The AE-9 needs it; without it
   probing the card hard-locks the machine.
2. `0002-ALSA-hda-ca0132-add-Sound-Blaster-AE-9-support.patch`
   — CA0132 quirk, Windows-style bring-up, DSP loader/overlay, ACM UART,
   mixer controls, output routing, capture and Direct Mode.

Both pass `scripts/checkpatch.pl --no-tree` (0 errors, 0 warnings) and the
resulting sources build against the 7.2.14 kernel headers.

The split submission series is in `series/`: 24 patches plus a cover
letter, all checkpatch-clean and based on the current `for-next`.  It
follows the feature order below.  `0002` above is the same code squashed
into one patch for a quick read.

- base quirk, PCI table, pin configuration and the Windows-style bring-up;
- DSP loader, ASI/PLL, the output-connect overlay and the 8051 hooks;
- output routing including analog 5.1 (rear pin 0x11, SABRE mute, balanced
  DSP trims), jack detection and auto-detect; the line-out pins are
  `NO_PRESENCE` so every analog profile stays available;
- ACM UART service, SBX light, knob, display and buttons;
- shared Headphone+LO volume and the AE-9 mixer controls;
- capture (main and secondary codec);
- Direct Mode and rate handling;
- the AE-9 headphone gain is left to the ACM's 3-position switch,
  with the ES9038 trims kept at 0 dB (and a label fix for the
  existing AE-5 control).

The **out-of-tree tree** in `driver/` builds against v7.0 through v7.3.
The codec driver is based on v7.0 and its private headers follow v7.3.10;
`snd-hda-core` follows v7.3.10.  API changes that stable kernels backport
at different releases are switched on by probing the target kernel's
headers in the Makefiles, not by version checks.  The tree intentionally
keeps the scoped `hdac_bus_needs_posted_flush()` helper: the DKMS package
replaces `snd-hda-core` for every controller, so the readbacks should only
be paid on the AE-9.  `patches/0001` is the generic upstream version, where
the extra read is harmless on other controllers.

Creative's firmware and driver binaries are not included and are not
redistributed by this directory.
