# Guía para probadores

HyperVenom es una beta que solo ha corrido en **una consola**: una PS5 original con firmware 11.60 y Linux 7.3.3. La tuya puede portarse distinto, y eso es lo que queremos saber. [In English](TESTING.md).

## Quién puede probarlo

Tú, si ya arrancas Linux en tu PS5, sabes usar una terminal y tienes **respaldo de todos los discos que vas a conectar**.

Mejor espera si:

- Tienes una **PS5 Pro**. Hay reportes de que `kexec`, con lo que arranca HyperVenom, le deja la pantalla apagada.
- `host/check.sh` dice `NOT READY`, sobre todo si el kernel no controla el ventilador.
- Tu sistema no está en ext4 o está cifrado.
- Necesitas ese disco para trabajar mañana.

## Qué puede salir mal

| Riesgo | Qué debes saber |
|---|---|
| Pantalla negra | Espera un minuto y mantén apretado el botón de encendido hasta que se apague. Tendrás que pasar otra vez por tu cargador de Linux |
| Trabajo perdido | El salto cierra todo. Guarda antes |
| Archivos dañados en un disco | Puede pasar si lo desconectas con un sistema abierto. Expúlsalo desde el menú |
| Calor | HyperVenom avisa a 88 °C, cierra el sistema a 92 °C y apaga la consola a 97 °C. Esta protección solo se ha probado con sensores simulados: **no dejes sola la consola** en las primeras pruebas |
| Tu consola | No escribe en el almacenamiento interno ni en el sistema de la PS5. Nadie puede prometer que no pasará nada: lo haces bajo tu propio riesgo |

**Detente y apaga la consola** si el ventilador sigue callado mientras sube la temperatura, si huele a caliente, o si la luz respira en naranja y no para.

## Antes de empezar

1. Respalda tus discos. Desconecta los que no necesites.
2. `sudo host/check.sh`
3. Construye, instala y comprueba la carga, como dice la [guía completa](GUIDE.md#quick-start).
4. Ten a mano un teclado USB. Usa el DualSense con cable: no lo emparejes por Bluetooth.

## Las pruebas

Ve en orden y detente en el primer fallo grave: ese reporte ya sirve.

**Primera ronda, 15 minutos**

- [ ] 1. `hypervenom` muestra el menú. Anota cuánto tiempo queda negra la pantalla
- [ ] 2. Toca algo antes de 15 segundos. La imagen, los colores y los textos se ven bien
- [ ] 3. El mouse, el teclado y el mando se mueven por el menú
- [ ] 4. Abre tu sistema. Funcionan el escritorio, la red, el sonido y el mando
- [ ] 5. Vuelve con el icono de HyperVenom o con `hypervenom`. Regresa el menú
- [ ] 6. Abre otra vez el mismo sistema
- [ ] 7. Apaga la consola desde el menú. Tu arranque normal sigue como antes

**Segunda ronda, si pasó la primera**

- [ ] 8. Reinicia dentro del sistema, sin tocar nada: se abre otra vez el mismo
- [ ] 9. Expulsa un disco, desconéctalo y vuelve a conectarlo
- [ ] 10. Abre un sistema de un segundo disco
- [ ] 11. Aprieta los dos sticks 10 segundos: no debe pasar nada
- [ ] 12. Cinco regresos al menú seguidos
- [ ] 13. Dos horas de uso normal o juegos. Anota la temperatura más alta

**Solo con un disco que puedas perder**

- [ ] 14. Varios sistemas en un disco (`scripts/make-subcart.sh`)
- [ ] 15. Desconecta el disco con su sistema abierto. Debe regresar el menú. Después revisa ese disco con `e2fsck`

## Envía tu reporte

Un fallo vale tanto como un acierto. Desde tu Linux normal:

```sh
sudo host/report.py > mi-report.txt
```

Quita números de serie, direcciones MAC e IP, nombres y tu zona horaria, y no envía nada. **Léelo antes de compartirlo**: pueden quedar nombres de discos o de juegos.

Agrega: modelo de PS5 (el número `CFI-` de la etiqueta, nunca el de serie), firmware, cargador, kernel, TV o monitor, qué pruebas pasaron y cuáles no, y qué viste. Si la pantalla quedó negra, ayuda una foto de la luz de la consola.

Nunca adjuntes imágenes construidas, firmware, llaves ni archivos de Sony.

## Dejar todo como estaba

```sh
sudo host/install.sh --uninstall
```

Después apaga la consola por completo. Los registros se quedan en `/var/log/hypervenom`.

## ¿Cuándo estará listo para más gente?

Cuando cinco consolas de al menos dos modelos pasen la primera ronda, tres de ellas la segunda, y no quede abierto ningún reporte de calor o de archivos dañados.
