# Isolated execution on a qcow2 overlay

The extractor can be compiled inside the already-provisioned Windows VM without
writing to its base image. `prepare_overlay.sh` creates a fresh overlay and tries
to inject the code, the x86 dependencies, a City1/City2 fixture and a startup
entry. It does not boot the VM. When re-injecting into an existing layer it
replaces only the known payload and deletes the transient outputs listed under
`C:\gr2-spike`; successful results must have been uploaded beforehand.

The default fixture is
`bin/pack/Zone/ymir work/zone/b/obj/general_obj_brazier.gr2`, with SHA-256
`130c2a0a8011f21e442bf1b17317fa48cc4ca3359aba2760806605a73ab7d7d3`.

## Exact steps

1. A disposable layer was already created and verified at:

   ```text
   /tmp/metin2-gr2-spike.YFFQ0y/win-overlay.qcow2
   ```

   The first inspection revealed that the inherited NTFS was flagged `unclean`.
   libguestfs refused to write and the layer stayed intact (`qemu-img check`
   with no errors and 196 KiB at that point). The overlay was then booted on its
   own, a clean shutdown was requested, and the spike could be injected and run.
   Its current size is no longer the one from that initial check. Do not force
   the mount, and do not use `ntfsfix`/`remove_hiberfile`.

2. In another terminal, start the existing local receiver:

   ```bash
   python3 /var/mnt/games/metin2-buildvm/upload_server.py
   ```

3. Boot **that overlay**, with no ISO, and wait until Windows has fully started:

   ```bash
   cd /var/home/enrique/Escritorio/metin2-godot
   spikes/gr2_windows/boot_overlay.sh \
     /tmp/metin2-gr2-spike.YFFQ0y/win-overlay.qcow2
   ```

4. From another terminal, request a clean ACPI shutdown (not `quit`, and do not
   kill the QEMU process):

   ```bash
   printf 'system_powerdown\n' | socat - \
     UNIX-CONNECT:/tmp/metin2-gr2-spike.YFFQ0y/qemu-monitor.sock
   ```

5. Once QEMU has exited, inject into that same, now-sane layer:

   ```bash
   spikes/gr2_windows/prepare_overlay.sh --inject-existing \
     /tmp/metin2-gr2-spike.YFFQ0y/win-overlay.qcow2
   ```

6. Boot again with `boot_overlay.sh`. This time Windows builds for x86, extracts
   OBJ/MTL/JSON, uploads logs and results to the receiver and shuts itself down.

QEMU stays in the foreground until each shutdown. No installation or
configuration ISO is attached. The diagnostic VNC listens by default only on
`127.0.0.1:5908`.

Remote artifacts are stored with the UTC prefix `gr2-spike-<UTC>-` under
`/var/mnt/games/metin2-buildvm/out`. If guest-to-host networking fails, they
remain in `C:\gr2-spike` inside the overlay.

## Invariants and risks

- The overlay depends on the exact path and contents of
  `/var/mnt/games/metin2-buildvm/win.qcow2`. That base must not be moved,
  replaced or booted writable while the layer is in use.
- Creation requires a fresh directory. Re-injection checks that the layer and
  the startup entry are the expected ones; it replaces only the known payload
  and resets the explicit list of transient artifacts.
- Boot verifies that the layer references exactly the expected base and refuses
  to run if it detects another QEMU, busy files, an occupied VNC port or a
  missing receiver.
- Auto-start is configured in the original VM with a high counter; the global
  `Startup` entry was empty apart from `desktop.ini` when inspected read-only.
- `granny2.dll`, `granny24.lib`, their headers and the GR2 keep their own
  licensing terms. They are copied from the local client into the overlay and
  are not versioned.
- This spike only validates static meshes. Texture remapping and an axis/scale
  hypothesis already work in the viewer, but the golden comparison,
  `InitialPlacement`, skinning, animation, LOD and the final GLB pipeline are
  still missing.
