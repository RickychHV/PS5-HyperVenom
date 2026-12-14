# Empieza aquí 👋

¿Nuevo en esto? Esta página explica, sin tecnicismos, **para qué sirve HyperVenom y cómo se usa**. [In English](START-HERE.md).

## ¿Para qué sirve?

Si ya usas Linux en tu PS5, seguro te ha pasado:

- 😩 **Se movió el cable del disco USB** y la consola se trabó. Hay que apagarla y repetir todo el exploit.
- 😩 **Quieres cambiar de sistema** (de Ubuntu a Bazzite, por ejemplo) y tienes que apagar y repetir el exploit otra vez.

HyperVenom pone un **menú que vive en la memoria RAM** de la PS5, no en el disco. Así:

- ✅ Si el cable se mueve, la consola **no se cae**: vuelves al menú y conectas otra vez.
- ✅ Para cambiar de sistema, **apagas el sistema y eliges otro** en el menú. Sin repetir el exploit.
- ✅ Vigila la **temperatura** y deja el ventilador en automático.
- ✅ **Tu Ubuntu de la computadora funciona en la PS5** tal como está: los controladores de la PS5 vienen de la RAM.
- ✅ **Corres el cargador una sola vez** y cambias de sistema cuantas veces quieras.
- ✅ **Todo cabe en un solo USB**: HyperVenom y todos tus sistemas.

Piensa en la PS5 como una consola de cartuchos: **HyperVenom es la consola y cada disco con Linux es un cartucho.**

## ¿Qué necesito?

- [ ] Una PS5 que ya arranque Linux. Solo se ha probado en una **PS5 original** (firmware 11.60); la Slim no se ha probado y la Pro todavía no funciona.
- [ ] Un disco USB con Ubuntu o Debian que ya funcione en tu PS5.
- [ ] Un **respaldo** de ese disco. Siempre.
- [ ] Un teclado USB y un mando DualSense con cable.
- [ ] 30 minutos y paciencia.

## ¿Cómo se usa? Paso a paso

Todo se hace **en la PS5, dentro de tu Ubuntu**, abriendo una **Terminal** (búscala en el menú de aplicaciones). Copia cada línea, pégala con `Ctrl+Shift+V` y presiona Enter.

**1. Descarga HyperVenom**

```sh
git clone https://github.com/RickychHV/PS5-HyperVenom.git
cd PS5-HyperVenom
```

**2. Revisa que tu consola esté lista.** Solo lee, no cambia nada:

```sh
sudo host/check.sh
```

Si dice `NOT READY`, detente y lee lo que explica.

**3. Arma tu imagen.** Tarda unos minutos:

```sh
scripts/build-ramhost-initramfs.sh --base "/boot/initrd.img-$(uname -r)" --output build/hypervenom.img
```

**4. Instálala.** No borra nada de tu sistema:

```sh
sudo host/install.sh build/hypervenom.img
```

**5. Guarda tu trabajo y arranca el menú:**

```sh
hypervenom
```

Tu Ubuntu se cierra y aparece el menú de HyperVenom. 🎉

## En el menú

| Quiero… | Hago… |
|---|---|
| Abrir un sistema | Lo elijo y presiono **Iniciar** (o ✕ en el mando) |
| Volver al menú | Apago el sistema normalmente, o abro su icono de HyperVenom |
| Sacar un disco | Botón de **expulsar** ⏏ y espero la luz naranja |
| Cambiar el idioma o la hora | Arriba a la derecha |
| Apagar la PS5 | Botón **Apagar** |

**La luz de la PS5 te dice qué pasa:** morada = menú · azul respirando = espera, no desconectes · blanca = sistema en marcha · naranja = ya puedes sacar el disco · rosa rápida = algo falló, mira la pantalla.

## Si algo sale mal

- **Pantalla negra:** espera un minuto, luego mantén el botón de encendido hasta que se apague. Vuelves a arrancar Linux como siempre.
- **Quiero quitarlo:** `sudo host/install.sh --uninstall` y todo queda como antes.
- **Huele a caliente o el ventilador no suena:** apaga la consola de inmediato.

## ¿Te atoraste? Pregúntale a una IA 🤖

Abre esta carpeta con tu asistente de IA (Claude Code, Copilot, Cursor…) y escribe:

> *Lee AGENTS.md y guíame paso a paso para instalar HyperVenom en mi PS5. Sé muy poco de Linux.*

El archivo [`AGENTS.md`](../AGENTS.md) le explica el proyecto y las reglas de seguridad, para que te ayude sin poner en riesgo tu consola.

## Palabras raras, explicadas

| Palabra | Qué es |
|---|---|
| **Exploit / cargador (loader)** | Lo que abre la puerta para que la PS5 arranque Linux. No es parte de HyperVenom: lo bajas de sus autores |
| **Kernel** | El corazón de Linux, el que habla con el hardware de la PS5 |
| **RAM** | La memoria rápida de la consola. Lo que está ahí no depende del disco |
| **Imagen (initramfs)** | El paquete con HyperVenom que se carga en la RAM. Tú la armas en el paso 3 |
| **Sistema invitado / cartucho** | Cada Linux que abres desde el menú |
| **Subcartucho** | Un sistema guardado como archivo `.img`, para tener varios en un disco (van un poco más lentos) |

¿Quieres saber todo a detalle? Lee la [guía completa](GUIDE.md).
