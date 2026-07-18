# Ejecución aislada en una overlay qcow2

El extractor se puede compilar dentro de la VM de Windows ya aprovisionada sin
escribir en su imagen base. `prepare_overlay.sh` crea una overlay nueva e intenta
inyectar el código, las dependencias x86, un fixture de City1/City2 y una entrada
de inicio de sesión. No arranca la VM. Al reinyectar una capa existente reemplaza
solo el payload conocido y elimina los outputs transitorios enumerados bajo
`C:\gr2-spike`; los resultados exitosos deben haberse subido antes.

El fixture predeterminado es
`bin/pack/Zone/ymir work/zone/b/obj/general_obj_brazier.gr2`, con SHA-256
`130c2a0a8011f21e442bf1b17317fa48cc4ca3359aba2760806605a73ab7d7d3`.

## Pasos exactos

1. Ya se creó y verificó una capa desechable en:

   ```text
   /tmp/metin2-gr2-spike.YFFQ0y/win-overlay.qcow2
   ```

   La primera inspección reveló que el NTFS heredado estaba marcado como
   `unclean`. libguestfs rehusó escribir y la capa seguía intacta
   (`qemu-img check` sin errores y 196 KiB en aquel punto). Después se arrancó
   únicamente la overlay, se solicitó un apagado limpio y se pudo inyectar y
   ejecutar el spike. Su tamaño actual ya no es el de aquella comprobación
   inicial. No se debe forzar el montaje ni usar
   `ntfsfix`/`remove_hiberfile`.

2. Iniciar en otra terminal el receptor local ya existente:

   ```bash
   python3 /var/mnt/games/metin2-buildvm/upload_server.py
   ```

3. Arrancar **esa overlay**, sin ISO, y esperar a que Windows haya iniciado
   completamente:

   ```bash
   cd /var/home/enrique/Escritorio/metin2-godot
   spikes/gr2_windows/boot_overlay.sh \
     /tmp/metin2-gr2-spike.YFFQ0y/win-overlay.qcow2
   ```

4. Desde otra terminal, solicitar un apagado ACPI limpio (no `quit` ni matar el
   proceso QEMU):

   ```bash
   printf 'system_powerdown\n' | socat - \
     UNIX-CONNECT:/tmp/metin2-gr2-spike.YFFQ0y/qemu-monitor.sock
   ```

5. Cuando QEMU haya terminado, inyectar sobre la misma capa ya saneada:

   ```bash
   spikes/gr2_windows/prepare_overlay.sh --inject-existing \
     /tmp/metin2-gr2-spike.YFFQ0y/win-overlay.qcow2
   ```

6. Arrancar de nuevo con `boot_overlay.sh`. Esta vez Windows compila para x86,
   extrae OBJ/MTL/JSON, sube logs y resultados al receptor y se apaga solo.

QEMU queda en primer plano hasta cada apagado. No se adjunta ninguna ISO de
instalación o configuración. VNC de diagnóstico escucha por defecto solo en
`127.0.0.1:5908`.

Los artefactos remotos se guardan con prefijo UTC `gr2-spike-<UTC>-` bajo
`/var/mnt/games/metin2-buildvm/out`. Si la red invitado-host falla, permanecen
en `C:\gr2-spike` dentro de la overlay.

## Invariantes y riesgos

- La overlay depende del path y contenido exactos de
  `/var/mnt/games/metin2-buildvm/win.qcow2`. No se debe mover, reemplazar ni
  arrancar esa base en escritura mientras se use la capa.
- La creación exige un directorio nuevo. La reinyección comprueba que la capa y
  la entrada de inicio son las esperadas; solo reemplaza el payload conocido y
  reinicia la lista explícita de artefactos transitorios.
- El arranque verifica que la capa referencia exactamente la base esperada y se
  niega si detecta otro QEMU, ficheros ocupados, el puerto VNC ocupado o ausencia
  del receptor.
- El inicio automático está configurado en la VM original con un contador alto;
  la entrada global `Startup` estaba vacía salvo `desktop.ini` al inspeccionarla
  en solo lectura.
- `granny2.dll`, `granny24.lib`, sus cabeceras y el GR2 conservan sus condiciones
  de licencia. Se copian desde el cliente local a la overlay y no se versionan.
- Este spike solo valida mallas estáticas. La remapificación de texturas y una
  hipótesis de ejes/escala ya funcionan en el visor, pero faltan comparación
  dorada, `InitialPlacement`, skinning, animación, LOD y el pipeline GLB final.
