# El host como nuevo en cada salto

Idea de Riky.ch (2026-12-13): como Deep Freeze, pero para el host que vive en la RAM. Primero se pensó en tomar una foto del host
limpio y restaurarla. Riky.ch propuso algo mejor: **recargar el kernel cada vez que se vuelve al menú, para que sea nuevo de verdad.**

> **Desde la 3.9** existe `hypervenom.keep-kernel=1`, pedida por Riky.ch: no hay salto y `lib/keep` limpia lo conocido. Lo de abajo describe el modo normal, sin esa opción.

## Reglas

1. **Cada sistema empieza con un kernel recién arrancado.** No queda nada del anterior: ni procesos, ni ajustes, ni controladores.
2. **Los discos no se congelan.** Los archivos y programas de cada Ubuntu conservan sus cambios.
3. **El hardware manda.** El kernel nuevo detecta lo que esté conectado en ese momento.
4. **La temperatura es lo primero.** No se salta con la consola a 80 °C o más, ni si no se puede leer la temperatura, y el ventilador
   pasa a automático antes de saltar. La protección arranca otra vez en cuanto cargan los controladores, antes de buscar la pantalla.
   Ningún sistema se abre sin sensores.

## Cómo funciona (`initramfs/lib/reload`)

1. El sistema se cierra y HyperVenom suelta su disco.
2. Carga el kernel (va dentro de la imagen) y la propia imagen, que sigue en la RAM gracias a `retain_initrd`. No hace falta ningún disco.
3. Salta con kexec. La pantalla se queda negra unos segundos y vuelve el menú.

- Se conservan: idioma, zona horaria, hora, aviso del último cierre y modo lento de los adaptadores USB que fallan.
- No se conserva: la pantalla segura de 1080p.
- Si el kernel nuevo no se puede cargar, el menú se abre con el mismo de antes.
- Si un sistema solo se reinicia, sin volver al menú, sigue en el mismo kernel.

## Límites

- La consola no se apaga en el salto: la gráfica se inicia otra vez, pero sin corte de corriente.
- Si tras el salto la pantalla queda negra más de un minuto, hay que apagar con el botón. El sistema ya estaba cerrado y su disco, a salvo.
