# Armar una memoria USB con HyperVenom

Del código de este repositorio a una memoria que abre HyperVenom en la PS5. Si usas una IA, dale la versión en inglés, que trae instrucciones para ella: [BUILD-USB.md](BUILD-USB.md).

> **Usa tu Linux fácil, sin batallar.** El kernel de la PS5, sus controladores y su firmware ya van en la imagen de HyperVenom, en la RAM. Tu Ubuntu, u otro [sistema compatible](#qué-linux-puedo-usar), no necesita un kernel especial ni archivos de la PS5: lo instalas en un disco USB como en cualquier PC, lo conectas y lo eliges en el menú.

## Pídeselo a tu IA

Abre esta carpeta con Claude Code, Copilot, Cursor u otro asistente y escribe:

> *Lee AGENTS.md y docs/BUILD-USB.md y guíame paso a paso, en español, para armar mi memoria USB de HyperVenom. Sé muy poco de Linux. No escribas en ningún disco sin preguntarme antes.*

## Qué necesitas

El repositorio no incluye nada de esto, porque no es nuestro para repartirlo:

- Una PS5 que ya arranque Linux, con Ubuntu o Debian en ext4. Hace falta **una vez**, para armar la imagen: de ahí salen el kernel, los controladores y el firmware.
- Una PS5 **liberada** y un cargador de Linux para su firmware, descargado de [sus autores](../README.md#-credits). Solo se probó en 11.60; las demás compatibilidades las indican los autores del cargador.
- Una memoria o disco USB con una partición **FAT32** y 300 MB libres.
- Un respaldo de tus discos.

## Paso a paso

Todo se hace en la PS5, dentro de su Linux, en una terminal abierta en esta carpeta.

**1. Revisa la consola.** Solo lee. Debe terminar en `READY`:

```sh
sudo host/check.sh
```

**2. Arma la imagen.** Debe terminar en `Created build/hypervenom.img`:

```sh
v=$(uname -r)
mkdir -p build
scripts/build-ramhost-initramfs.sh --base "/boot/initrd.img-$v" --output build/hypervenom.img
```

**3. Prepara los archivos de la memoria.** Todavía no toca ningún disco:

```sh
python3 scripts/build-usb-direct.py build/hypervenom.img "/boot/vmlinuz-$v" /boot/efi build/usb
```

Esta forma necesita un cargador que acepte archivos de cualquier tamaño. Se probó en una PS5 real (11.60) con el de [PS5 Bazzite Deck](https://github.com/VivaLaVent/ps5-bazzite-deck). Si el tuyo solo acepta tamaños exactos, usa el puente: [paso 4b en inglés](BUILD-USB.md#step-4b-drive-with-the-bridge).

**Wi-Fi interno (opcional):** añade `hypervenom.keep-kernel=1 hypervenom.wifi-test=1` al final de la única línea de `build/usb/cmdline.txt`.

**4. Copia a la memoria.** Cambia la ruta por la de tu memoria. Si ya tiene un `bzImage`, detente: ahí arranca otro Linux ([qué hacer](BUILD-USB.md#on-a-drive-that-already-starts-linux)).

```sh
ls /media/tu-usuario/USB
cp -r build/usb/. /media/tu-usuario/USB/
sync
```

Expúlsala desde el escritorio.

**5. Arranca.** Apaga la PS5 por completo, conecta solo esa memoria y abre el exploit y el cargador como siempre. Cuando salga el menú, con la luz morada, conecta el disco de tu Linux y presiona **Iniciar**.

Si la pantalla sigue negra después de un minuto, mantén el botón de encendido hasta que se apague. La consola no cambió en nada.

## Sin memoria USB: desde la propia PS5

El cargador de PS5 Bazzite Deck 3.4.5 también busca sus archivos en `/data/PS5/Linux/`, dentro del almacenamiento de la consola, cuando ninguna memoria USB los tiene. Copia ahí los mismos cuatro archivos de `build/usb` (`bzImage`, `initrd.img`, `cmdline.txt`, `vram.txt`) con un cliente FTP, usando un servidor FTP en la consola liberada, y HyperVenom arranca sin nada conectado. Otros cargadores quizá solo lean memorias USB.

Combina bien con un Linux en el M.2 interno: prepáralo con `m2_init` de [ps5-linux-tools](https://github.com/ps5-linux/ps5-linux-tools) (borra el M.2 y la PS5 ya no lo usa para juegos) y copia tu sistema ahí en ext4. En `cmdline.txt` cambia `hypervenom.log=USB` por `hypervenom.log=UUID=<la partición del M.2>`, y si la línea tiene `root=`, que apunte también al M.2.

- Si conectas una memoria USB con los cuatro archivos, el cargador la prefiere: guárdala como rescate.
- Al actualizar el kernel o HyperVenom, vuelve a copiar los archivos a `/data/PS5/Linux/`.
- Si no arranca, el cargador deja el motivo en `/data/linuxdebug/loader.log`.

Se probó en una PS5 real (11.60): menú, Ubuntu 24.04 en el M.2 y Wi-Fi interno, sin ninguna memoria USB.

## ¿Qué Linux puedo usar?

| Sistema | En una PS5 real |
|---|---|
| Ubuntu 24.04 | Funciona |
| Ubuntu 26.04, instalado con el kernel normal de PC | Funciona |
| Debian 13 y Bazzite | Funcionan, como archivos `.img` en un disco |
| Otra distro con `systemd` en ext4 | Debería funcionar, sin probar. Cuéntanos |
| btrfs, xfs, sistemas cifrados, discos de instalación | Todavía no |

## No compartas

La carpeta `build/`, la memoria ya armada, los registros de `hypervenom/registro` ni `ps5-bt-sync.json`, que tiene las claves Bluetooth de tu consola.
