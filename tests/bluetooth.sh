#!/bin/bash
# The console pairings: read, lent to a system and taken back. Made-up keys, everything in RAM.
# usage: sudo tests/bluetooth.sh
[ "$(id -u)" = 0 ] || { echo "needs root"; exit 2; }
lib=$(cd "$(dirname "$0")/../initramfs/lib" && pwd)
exec unshare -m sh -s "$lib" <<'E'
mount --make-rprivate /; mkdir -p /hypervenom /run/t; mount -t tmpfs tmpfs /hypervenom; mount -t tmpfs tmpfs /run/t
cp -R "$1"/. /hypervenom/; printf '#!/bin/sh\n' > /hypervenom/log; chmod +x /hypervenom/*
export HV_STATE=/run/t/s; b=$HV_STATE/bluetooth; mkdir -p $b; A=AA:BB:CC:DD:EE:01; K=$(printf 'A%.0s' $(seq 32)); P=11:22:33:44:55:66; Q=11:22:33:44:55:77
j='{"version":2,"adapter":null,"devices":[{"peer":"'$P'","name":"DualSense Wireless Controller","type":4,"class":9480,"key":"'$K'"},{"peer":"'$Q'","name":"Wireless Controller","type":4,"class":9480,"key":"'$K'"}],"skipped":0}'
echo "$j" | /hypervenom/bluetooth bonds $b/bonds $A; echo $A > $b/adapter
ls $b/bonds/$A | tr '\n' ' '; grep -c "^Key=$K" $b/bonds/$A/$P/info
echo '{"version":3}' | /hypervenom/bluetooth bonds /run/t/x $A; [ -e /run/t/x ] && echo FAIL || echo "ok   formato desconocido rechazado"
g=/run/t/g; mkdir -p $g/var/lib/bluetooth/$A/$P; echo VIEJA > $g/var/lib/bluetooth/$A/$P/info
unshare -m sh -c "/hypervenom/bluetooth lend $g; grep -q '^Key=$K' $g/var/lib/bluetooth/$A/$P/info && echo 'ok   el sistema ve la clave de la consola'; grep -q 0x00010001 $g/var/lib/bluetooth/$A/cache/$P && echo 'ok   y la ficha'"
/hypervenom/bluetooth return $g; echo "queda en el disco: $(cd $g/var/lib/bluetooth; find . -type f) = $(cat $g/var/lib/bluetooth/$A/$P/info)"
mkdir -p /run/t/g2/var/lib/bluetooth; unshare -m /hypervenom/bluetooth lend /run/t/g2; /hypervenom/bluetooth return /run/t/g2; find /run/t/g2/var/lib/bluetooth -mindepth 1 | grep . || echo "ok   no deja nada en un sistema sin vinculos"
E
