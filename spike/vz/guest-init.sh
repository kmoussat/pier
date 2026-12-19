#!/bin/sh
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
/bin/busybox --install -s /bin 2>/dev/null
mount -t proc proc /proc; mount -t sysfs sys /sys; mount -t devtmpfs dev /dev
echo "PIER-VM: kernel $(uname -r) up"
modprobe virtio_pci 2>&1; modprobe virtio_blk 2>&1
i=0; while [ ! -b /dev/vda ] && [ $i -lt 30 ]; do sleep 0.2; i=$((i+1)); done
if [ ! -b /dev/vda ]; then echo "PIER-VM: no disk"; poweroff -f; fi
echo "PIER-VM: disk /dev/vda $(cat /sys/block/vda/size) sectors"
mkdir -p /tmp/x
7z l /dev/vda 2>&1 | head -30
7z x -y -o/tmp/x /dev/vda >/tmp/7z.log 2>&1; echo "PIER-VM: 7z exit $?"
echo "PIER-VM: files: $(find /tmp/x -type f | wc -l)"
find /tmp/x -type f | head -20
echo "PIER-VM: done"
poweroff -f
