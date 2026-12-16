# GPU: 36, 38 o 40 unidades de cómputo (experimental)

> [!WARNING]
> **Esto es una prueba, no una función.** Enciende partes de la GPU que la fábrica apagó, quizá por algo. Puede colgar la GPU, y cada consola es distinta. Hazlo solo si sabes apagar la consola a la fuerza, volver a abrir el cargador y deshacerlo, como se explica abajo. Bajo tu propio riesgo. [In English](GPU-UNLOCK.md).

La GPU de la PS5 tiene **40 unidades de cómputo (CU)**, hechas en pares llamados WGP (un WGP = 2 CU). De fábrica solo vienen **36** encendidas: dos WGP están apagados, y **cuáles son cambia de una consola a otra**. El kernel de [ps5-linux](https://github.com/ps5-linux/ps5-linux-patches) tiene una opción, `amdgpu.ps5_cu_unlock`, que los vuelve a encender para hacer pruebas. HyperVenom solo pasa la opción: el kernel que mantiene en RAM y los sistemas que arranca heredan la misma línea de `cmdline.txt`.

Depende de la suerte, como echar dos volados:

| Tu consola | Resultado |
|---|---|
| Los dos WGP extra salen buenos | **40 de 40** |
| Solo uno sale bueno | **38**: te quedas con el bueno y vuelves a apagar el malo |
| Ninguno sale bueno | Te quedas en **36** (lo normal) |

## Cómo se ve un WGP malo

El juego o el escritorio se congela, y el registro del kernel dice:

```
amdgpu: ring gfx_0.0.0 timeout
```

El kernel de la PS5 no recupera la GPU, así que la pantalla se queda congelada. Mantén el botón de encendido hasta que la consola se apague, y vuelve a abrir el exploit y el cargador. El sistema de la PS5 no se toca: la opción vive solo en el `cmdline.txt` de Linux.

## Antes de empezar: deja un camino de regreso

**Nunca pongas un valor sin probar en el único lugar desde donde arranca tu consola.** Ponlo en una USB, y deja los archivos normales en otro lado:

- **Recomendado:** deja `/data/PS5/Linux/` (o tu disco principal) con el `cmdline.txt` normal, y prueba con una USB que tenga su propia copia de los cuatro archivos del cargador. El cargador de PS5 Bazzite Deck prefiere la USB cuando está conectada: para regresar, desconectas la USB y arrancas otra vez.
- Antes de cambiar un `cmdline.txt`, guarda una copia junto a él, por ejemplo `cmdline-36cu.txt`.
- Si un valor malo quedó en `/data/PS5/Linux/`, conecta una USB con los archivos normales, o regresa la copia por FTP desde el sistema de la PS5.

Cada valor es un nuevo arranque del cargador: para cambiarlo, edita `cmdline.txt`, apaga la consola por completo y arranca otra vez.

## Paso a paso

Todas las opciones van al final de la única línea de `cmdline.txt`.

**1. Prueba 40.** Agrega:

```
amdgpu.ps5_cu_unlock=3
```

Arranca Linux y revisa:

```sh
sudo dmesg | grep -E 'active_cu_number|ps5-40cu-enable'
```

Debe decir `active_cu_number 40`. Luego juega algo pesado **al menos 10 minutos**, con esto abierto en una terminal:

```sh
sudo dmesg -w | grep -i 'ring.*timeout'
```

Si no aparece nada, te tocó la suerte: quédate con 40. Si se congela, sigue.

**2. Encuentra tus dos WGP extra.** Las líneas `ps5-40cu-enable` muestran, para cada parte de la GPU (`se`, `sh`), el valor que traía de fábrica (el `CC=` antes de la flecha):

| Primer valor `CC=` | WGP extra en esa parte |
|---|---|
| `0xffe00000` | ninguno, ya venía completa |
| `0xffe10000` | WGP 0 |
| `0xffe20000` | WGP 1 |
| `0xffe40000` | WGP 2 |
| `0xffe80000` | WGP 3 |
| `0xfff00000` | WGP 4 |

Debes encontrar dos. En la consola de prueba fueron `se=0 sh=1` WGP 4 y `se=1 sh=1` WGP 3.

**3. Prueba 38, un WGP a la vez.** Deja `amdgpu.ps5_cu_unlock=3` y apaga **uno** de los dos con `amdgpu.disable_cu=SE.SH.WGP` (en esta GPU el último número cuenta WGP, no CU sueltas). En la consola de prueba:

| Prueba | Opciones | Apaga | Conserva |
|---|---|---|---|
| Par 1 | `amdgpu.ps5_cu_unlock=3 amdgpu.disable_cu=1.1.3` | se 1, sh 1, WGP 3 | se 0, sh 1, WGP 4 |
| Par 2 | `amdgpu.ps5_cu_unlock=3 amdgpu.disable_cu=0.1.4` | se 0, sh 1, WGP 4 | se 1, sh 1, WGP 3 |

Usa tus propios números del paso 2. Revisa que diga `active_cu_number 38`, y juega el mismo juego pesado 10 minutos con la misma terminal abierta. Prueba también el otro: si un par aguanta y el otro se congela, encontraste el WGP malo.

**4. Deja el resultado.** Cuando un valor aguante, copia ese `cmdline.txt` a donde tu consola arranca normalmente (por ejemplo `/data/PS5/Linux/` por FTP), guardando la copia del anterior. Si ninguno aguanta, quita las opciones y quédate en 36.

Para ver cuántas tienes con un sistema abierto, sin el registro del arranque:

```sh
RADV_DEBUG=info vulkaninfo --summary | grep -E 'num_cu|cu_mask'
```

## Cómo se hizo y qué se gana

En la consola de prueba, paso a paso:

1. **Primero 40.** Arrancó bien (`active_cu_number 40`) y lo ligero funcionó. Titanfall 2 congeló la GPU a los 40 segundos más o menos, dos veces, a 57 °C: no era calor, era un WGP que no aguanta.
2. **Leer los valores de fábrica.** Las líneas `ps5-40cu-enable` mostraron los dos WGP extra: `se=0 sh=1` WGP 4 y `se=1 sh=1` WGP 3.
3. **Dos volados.** Se prepararon dos arranques, cada uno conservando solo uno de ellos. El par 1 arrancó con `active_cu_number 38`, y el mismo juego corrió 10 minutos sin un solo error. El sospechoso es el otro WGP (`se=1 sh=1` WGP 3).
4. **Se dejó fijo.** El `cmdline.txt` del par 1 se copió por FTP a `/data/PS5/Linux/`, guardando el anterior como copia. La consola ya arranca con 38, sin USB, y el controlador de Vulkan dice `num_cu = 38`.

**Qué se gana:** 2 unidades de cómputo más, 38 en vez de 36, cerca de **5.6 % más unidades de GPU** a la misma velocidad. Ese es el techo: no se midieron cuadros por segundo, y un juego limitado por el procesador, la memoria o la velocidad puede ganar menos, o nada. Mide tus juegos antes y después.

## Probado en una PS5 real

Una sola consola: PS5 original, firmware 11.60, Linux 7.3.3 (`linux-ps5`), HyperVenom desde `/data/PS5/Linux/`, Ubuntu 24.04 en el M.2, cargador PS5 Bazzite Deck 3.4.5.

| Valor | Resultado con Titanfall 2 (Steam, Proton) |
|---|---|
| 40 | **Se congeló** dos veces, a los 40 segundos más o menos (`ring gfx_0.0.0 timeout`), GPU a 57 °C, así que no fue calor |
| 38, par 1 | **Aguantó**: 10 minutos sin un solo error, GPU a 67 °C como máximo. Ahora es el arranque normal de esa consola |
| 38, par 2 | No se probó |

Es una consola y un juego. La tuya puede dar lo contrario: por eso cada consola tiene que probar sus propios pares. Los reportes son bienvenidos en los issues: tus líneas `ps5-40cu-enable`, qué probaste y qué aguantó.

## Créditos

`amdgpu.ps5_cu_unlock` y los mensajes `ps5-40cu-enable` vienen de los [parches del kernel de ps5-linux](https://github.com/ps5-linux/ps5-linux-patches). `amdgpu.disable_cu` es una opción del controlador de GPU de AMD del kernel Linux (GPL-2.0). HyperVenom no agrega código para esto, solo esta guía.
