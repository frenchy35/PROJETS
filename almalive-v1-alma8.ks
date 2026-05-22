# Alma Linux 8 Custom Live CD - Xfce + Firefox + PuTTY - FR
# v1-alma8: Forked from alma9 V14, adapted for AlmaLinux 8.10
#version=DEVEL
xconfig --startxonboot
keyboard 'us'
timezone Europe/Paris --utc
lang en_US.UTF-8
firewall --disabled

# Alma Linux 8 online repos
url --url="https://repo.almalinux.org/almalinux/8/BaseOS/x86_64/os/"
repo --name=appstream --baseurl="https://repo.almalinux.org/almalinux/8/AppStream/x86_64/os/"
repo --name=epel --baseurl="https://dl.fedoraproject.org/pub/epel/8/Everything/x86_64/"
repo --name=extras --baseurl="https://repo.almalinux.org/almalinux/8/extras/x86_64/os/"

network --bootproto=dhcp --device=link --activate
selinux --disabled
services --disabled="network,sshd" --enabled="NetworkManager"

# livemedia-creator options
shutdown
bootloader --location=none
clearpart --all --initlabel
rootpw --lock
reqpart
part / --size=6144

%packages
@core
@Xfce
@networkmanager-submodules
@fonts

firefox
putty
mousepad

# Admin tools
nano
vim-minimal
openssh-clients
nmap-ncat
bind-utils
mtr
curl
wget
tcpdump
openssl
rsync
htop
usbutils
pciutils
minicom
tmux

# X11
xorg-x11-server-Xorg
xorg-x11-xinit
xorg-x11-drv-evdev
xorg-x11-drv-fbdev
xorg-x11-drv-vmware

# Live boot
dracut-config-generic
dracut-live
kernel
kernel-modules
kernel-modules-extra

# Bootloader
syslinux
grub2
grub2-efi
grub2-efi-x64-cdboot
shim-x64
efibootmgr
memtest86+

# Live system utilities
initscripts
chkconfig
isomd5sum
system-logos

# Audio (PulseAudio - EL8 native, PipeWire not default in RHEL8)
pulseaudio
pulseaudio-utils
alsa-plugins-pulseaudio

# Display manager
lightdm

# French locale
glibc-langpack-fr

# Remove unnecessary packages (only known-safe exclusions)
-@dial-up
-@input-methods
-@standard
%end

%post
cat > /etc/rc.d/init.d/livesys << 'LIVESYS_EOF'
#!/bin/bash
#
# live: Init script for live image
#
# chkconfig: 345 00 99
# description: Init script for live image.
### BEGIN INIT INFO
# X-Start-Before: display-manager
### END INIT INFO

. /etc/init.d/functions

if ! strstr "$(cat /proc/cmdline)" rd.live.image || [ "$1" != "start" ]; then
    exit 0
fi

if [ -e /.liveimg-configured ] ; then
    configdone=1
fi

exists() {
    which $1 >/dev/null 2>&1 || return
    $*
}

livedir="LiveOS"
for arg in $(cat /proc/cmdline) ; do
  if [ "${arg##rd.live.dir=}" != "${arg}" ]; then
    livedir=${arg##rd.live.dir=}
    return
  fi
  if [ "${arg##live_dir=}" != "${arg}" ]; then
    livedir=${arg##live_dir=}
    return
  fi
done

# enable swaps unless requested otherwise
swaps=$(blkid -t TYPE=swap -o device)
if ! strstr "$(cat /proc/cmdline)" noswap && [ -n "$swaps" ] ; then
  for s in $swaps ; do
    action "Enabling swap partition $s" swapon $s
  done
fi
if ! strstr "$(cat /proc/cmdline)" noswap && [ -f /run/initramfs/live/${livedir}/swap.img ] ; then
  action "Enabling swap file" swapon /run/initramfs/live/${livedir}/swap.img
fi

mountPersistentHome() {
  if [ "${homedev##LABEL=}" != "${homedev}" -o "${homedev##UUID=}" != "${homedev}" ]; then
    homedev=$(/sbin/blkid -o device -t "$homedev")
  fi

  if [ "${homedev##mtd}" != "${homedev}" ]; then
    mountopts="-t jffs2"
  elif [ ! -b "$homedev" ]; then
    loopdev=$(losetup -f)
    if [ "${homedev##/run/initramfs/live}" != "${homedev}" ]; then
      action "Remounting live store r/w" mount -o remount,rw /run/initramfs/live
    fi
    losetup $loopdev $homedev
    homedev=$loopdev
  fi

  if [ "$(/sbin/blkid -s TYPE -o value $homedev 2>/dev/null)" = "crypto_LUKS" ]; then
    echo
    echo "Setting up encrypted /home device"
    plymouth ask-for-password --command="cryptsetup luksOpen $homedev EncHome"
    homedev=/dev/mapper/EncHome
  fi

  mount $mountopts $homedev /home
  if [ -d /home/home ]; then mount --bind /home/home /home ; fi
  [ -x /sbin/restorecon ] && /sbin/restorecon /home
  if [ -d /home/liveuser ]; then USERADDARGS="-M" ; fi
}

findPersistentHome() {
  for arg in $(cat /proc/cmdline) ; do
    if [ "${arg##persistenthome=}" != "${arg}" ]; then
      homedev=${arg##persistenthome=}
      return
    fi
  done
}

if strstr "$(cat /proc/cmdline)" persistenthome= ; then
  findPersistentHome
elif [ -e /run/initramfs/live/${livedir}/home.img ]; then
  homedev=/run/initramfs/live/${livedir}/home.img
fi

if ! strstr "$(cat /proc/cmdline)" nopersistenthome && [ -n "$homedev" ] ; then
  action "Mounting persistent /home" mountPersistentHome
fi

if [ -n "$configdone" ]; then
  exit 0
fi

# add live user with no passwd
action "Adding live user" useradd $USERADDARGS -c "Live System User" liveuser
passwd -d liveuser > /dev/null
usermod -aG wheel liveuser > /dev/null

# Remove root password lock
passwd -d root > /dev/null

# don't start cron/at
systemctl --no-reload disable crond.service 2> /dev/null || :
systemctl --no-reload disable atd.service 2> /dev/null || :
systemctl stop crond.service 2> /dev/null || :
systemctl stop atd.service 2> /dev/null || :

# Don't sync the system clock when running live
sed -i 's/rtcsync//' /etc/chrony.conf

# Mark things as configured
touch /.liveimg-configured

# add static hostname
echo "localhost" > /etc/hostname
LIVESYS_EOF

chmod 755 /etc/rc.d/init.d/livesys
/sbin/restorecon /etc/rc.d/init.d/livesys 2>/dev/null || :
/sbin/chkconfig --add livesys

# enable tmpfs for /tmp
systemctl enable tmp.mount

cat >> /etc/fstab << EOF
vartmp   /var/tmp    tmpfs   defaults   0  0
EOF

# Rebuild RPM DB
rm -f /var/lib/rpm/__db*
releasever=$(rpm -q --qf '%{version}\n' --whatprovides system-release 2>/dev/null || echo "8")
basearch=$(uname -i)
rpm --import /etc/pki/rpm-gpg/RPM-GPG-KEY-AlmaLinux 2>/dev/null || :
echo "Packages within this LiveCD"
rpm -qa 2>/dev/null | sort
rpm -qa 2>/dev/null | sort > /tmp/packages.txt

# Place manifest + kickstart on liveuser desktop
mkdir -p /etc/skel/Desktop/Infos_ISO
rpm -qa 2>/dev/null | sort > /etc/skel/Desktop/Infos_ISO/packages.txt
echo 'IyBBbG1hIExpbnV4IDggQ3VzdG9tIExpdmUgQ0QgLSBYZmNlICsgRmlyZWZveCArIFB1VFRZIC0gRlIKIyB2MS1hbG1hODogRm9ya2VkIGZyb20gYWxtYTkgVjE0LCBhZGFwdGVkIGZvciBBbG1hTGludXggOC4xMAojdmVyc2lvbj1ERVZFTAl4Y29uZmlnIC0tc3RhcnR4b25ib290CmtleWJvYXJkICd1cycKdGltZXpvbmUgRXVyb3BlL1BhcmlzIC0tdXRjCmxhbmcgZW5fVVMuVVRGLTgKZmlyZXdhbGwgLS1kaXNhYmxlZAoKIyBBbG1hIExpbnV4IDggb25saW5lIHJlcG9zCnVybCAtLXVybD0iaHR0cHM6Ly9yZXBvLmFsbWFsaW51eC5vcmcvYWxtYWxpbnV4LzgvQmFzZU9TL3g4Nl82NC9vcy8iCnJlcG8gLS1uYW1lPWFwcHN0cmVhbSAtLWJhc2V1cmw9Imh0dHBzOi8vcmVwby5hbG1hbGludXgub3JnL2FsbWFsaW51eC84L0FwcFN0cmVhbS94ODZfNjQvb3MvIgpyZXBvIC0tbmFtZT1lcGVsIC0tYmFzZXVybD0iaHR0cHM6Ly9kbC5mZWRvcmFwcm9qZWN0Lm9yZy9wdWIvZXBlbC84L0V2ZXJ5dGhpbmcveDg2XzY0LyIKcmVwbyAtLW5hbWU9ZXh0cmFzIC0tYmFzZXVybD0iaHR0cHM6Ly9yZXBvLmFsbWFsaW51eC5vcmcvYWxtYWxpbnV4LzgvZXh0cmFzL3g4Nl82NC9vcy8iCgpuZXR3b3JrIC0tYm9vdHByb3RvPWRoY3AgLS1kZXZpY2U9bGluayAtLWFjdGl2YXRlCnNlbGludXggLS1kaXNhYmxlZApzZXJ2aWNlcyAtLWRpc2FibGVkPSJuZXR3b3JrLHNzaGQiIC0tZW5hYmxlZD0iTmV0d29ya01hbmFnZXIiCgojIGxpdmVtZWRpYS1jcmVhdG9yIG9wdGlvbnMKc2h1dGRvd24KYm9vdGxvYWRlciAtLWxvY2F0aW9uPW5vbmUKY2xlYXJwYXJ0IC0tYWxsIC0taW5pdGxhYmVsCnJvb3RwdyAtLWxvY2sKcmVxcGFydApwYXJ0IC8gLS1zaXplPTYxNDQKCiVwYWNrYWdlcwpAY29yZQpAWGZjZQpAbmV0d29ya21hbmFnZXItc3VibW9kdWxlcwpAZm9udHMKCmZpcmVmb3gKcHV0dHkKbW91c2VwYWQKeGFyY2hpdmVyCgojIEFkbWluIHRvb2xzCm5hbm8KdmltLW1pbmltYWwKb3BlbnNzaC1jbGllbnRzCm5tYXAtbmNhdApiaW5kLXV0aWxzCm10cgpjdXJsCndnZXQKdGNwZHVtcApvcGVuc3NsCnJzeW5jCmh0b3AKdXNidXRpbHMKcGNpdXRpbHMKbWluaWNvbQp0bXV4CgojIFgxMQp4b3JnLXgxMS1zZXJ2ZXItWG9yZwp4b3JnLXgxMS14aW5pdAp4b3JnLXgxMS1kcnYtZXZkZXYKeG9yZy14MTEtZHJ2LWZiZGV2CnhvcmcteDExLWRydi12bXdhcmUKCiMgTGl2ZSBib290CmRyYWN1dC1jb25maWctZ2VuZXJpYwpkcmFjdXQtbGl2ZQprZXJuZWwKa2VybmVsLW1vZHVsZXMKa2VybmVsLW1vZHVsZXMtZXh0cmEKCiMgQm9vdGxvYWRlcgpzeXNsaW51eApncnViMgpncnViMi1lZmkKZ3J1YjItZWZpLXg2NC1jZGJvb3QKc2hpbS14NjQKZWZpYm9vdG1ncgptZW10ZXN0ODYrCgojIExpdmUgc3lzdGVtIHV0aWxpdGllcwppbml0c2NyaXB0cwpjaGtjb25maWcKaXNvbWQ1c3VtCnN5c3RlbS1sb2dvcwoKIyBBdWRpbyAoUHVsc2VBdWRpbyAtIEVMOCBuYXRpdmUsIFBpcGVXaXJlIG5vdCBkZWZhdWx0IGluIFJIRUw4KQpwdWxzZWF1ZGlvCnB1bHNlYXVkaW8tdXRpbHMKYWxzYS1wbHVnaW5zLXB1bHNlYXVkaW8KCiMgRGlzcGxheSBtYW5hZ2VyCmxpZ2h0ZG0KCiMgRnJlbmNoIGxvY2FsZQpnbGliYy1sYW5ncGFjay1mcgoKIyBSZW1vdmUgdW5uZWNlc3NhcnkgcGFja2FnZXMgKG9ubHkga25vd24tc2FmZSBleGNsdXNpb25zKQotQGRpYWwtdXAKLUBpbnB1dC1tZXRob2RzCi1Ac3RhbmRhcmQKJWVuZAoKJXBvc3QKY2F0ID4gL2V0Yy9yYy5kL2luaXQuZC9saXZlc3lzIDw8ICdMSVZFU1lTX0VPRicKIyEvYmluL2Jhc2gKIwojIGxpdmU6IEluaXQgc2NyaXB0IGZvciBsaXZlIGltYWdlCiMKIyBjaGtjb25maWc6IDM0NSAwMCA5OQojIGRlc2NyaXB0aW9uOiBJbml0IHNjcmlwdCBmb3IgbGl2ZSBpbWFnZS4KIyMjIEJFR0lOIElOSVQgSU5GTwojIFgtU3RhcnQtQmVmb3JlOiBkaXNwbGF5LW1hbmFnZXIKIyMjIEVORCBJTklUIElORk8KCi4gL2V0Yy9pbml0LmQvZnVuY3Rpb25zCgppZiAhIHN0cnN0ciAiJChjYXQgL3Byb2MvY21kbGluZSkiIHJkLmxpdmUuaW1hZ2UgfHwgWyAiJDEiICE9ICJzdGFydCIgXTsgdGhlbgogICAgZXhpdCAwCmZpCgppZiBbIC1lIC8ubGl2ZWltZy1jb25maWd1cmVkIF0gOyB0aGVuCiAgICBjb25maWdkb25lPTEKZmkKCmV4aXN0cygpIHsKICAgIHdoaWNoICQxID4vZGV2L251bGwgMj4mMSB8fCByZXR1cm4KICAgICQqCn0KCmxpdmVkaXI9IkxpdmVPUyIKZm9yIGFyZyBpbiAkKGNhdCAvcHJvYy9jbWRsaW5lKSA7IGRvCiAgaWYgWyAiJHthcmcjI3JkLmxpdmUuZGlyPX0iICE9ICIke2FyZ30iIF07IHRoZW4KICAgIGxpdmVkaXI9JHthcmcjI3JkLmxpdmUuZGlyPX0KICAgIHJldHVybgogIGZpCiAgaWYgWyAiJHthcmcjI2xpdmVfZGlyPX0iICE9ICIke2FyZ30iIF07IHRoZW4KICAgIGxpdmVkaXI9JHthcmcjI2xpdmVfZGlyPX0KICAgIHJldHVybgogIGZpCmRvbmUKCiMgZW5hYmxlIHN3YXBzIHVubGVzcyByZXF1ZXN0ZWQgb3RoZXJ3aXNlCnN3YXBzPSQoYmxraWQgLXQgVFlQRT1zd2FwIC1vIGRldmljZSkKaWYgISBzdHJzdHIgIiQoY2F0IC9wcm9jL2NtZGxpbmUpIiBub3N3YXAgJiYgWyAtbiAiJHN3YXBzIiBdIDsgdGhlbgogIGZvciBzIGluICRzd2FwcyA7IGRvCiAgICBhY3Rpb24gIkVuYWJsaW5nIHN3YXAgcGFydGl0aW9uICRzIiBzd2Fwb24gJHMKICBkb25lCmZpCmlmICEgc3Ryc3RyICIkKGNhdCAvcHJvYy9jbWRsaW5lKSIgbm9zd2FwICYmIFsgLWYgL3J1bi9pbml0cmFtZnMvbGl2ZS8ke2xpdmVkaXJ9L3N3YXAuaW1nIF07IHRoZW4KICBhY3Rpb24gIkVuYWJsaW5nIHN3YXAgZmlsZSIgc3dhcG9uIC9ydW4vaW5pdHJhbWZzL2xpdmUvJHtsaXZlZGlyfS9zd2FwLmltZwpmaQoKbW91bnRQZXJzaXN0ZW50SG9tZSgpIHsKICBpZiBbICIke2hvbWVkZXYjI0xBQkVMPX0iICE9ICIke2hvbWVkZXZ9IiAtbyAiJHtob21lZGV2IyNVVUlEPX0iICE9ICIke2hvbWVkZXZ9IiBdOyB0aGVuCiAgICBob21lZGV2PSQoL3NiaW4vYmxraWQgLW8gZGV2aWNlIC10ICIkaG9tZWRldiIpCiAgZmkKCiAgaWYgWyAiJHtob21lZGV2IyNtdGR9IiAhPSAiJHtob21lZGV2fSIgXTsgdGhlbgogICAgbW91bnRvcHRzPSItdCBqZmZzMiIKICBlbGlmIFsgISAtYiAiJGhvbWVkZXYiIF07IHRoZW4KICAgIGxvb3BkZXY9JChsb3NldHVwIC1mKQogICAgaWYgWyAiJHtob21lZGV2IyMvcnVuL2luaXRyYW1mcy9saXZlfSIgIT0gIiR7aG9tZWRldn0iIF07IHRoZW4KICAgICAgYWN0aW9uICJSZW1vdW50aW5nIGxpdmUgc3RvcmUgci93IiBtb3VudCAtbyByZW1vdW50LHJ3IC9ydW4vaW5pdHJhbWZzL2xpdmUKICAgIGZpCiAgICBsb3NldHVwICRsb29wZGV2ICRob21lZGV2CiAgICBob21lZGV2PSRsb29wZGV2CiAgZmkKCiAgaWYgWyAiJCgvc2Jpbi9ibGtpZCAtcyBUWVBFIC1vIHZhbHVlICRob21lZGV2IDI+L2Rldi9udWxsKSIgPSAiY3J5cHRvX0xVS1MiIF07IHRoZW4KICAgIGVjaG8KICAgIGVjaG8gIlNldHRpbmcgdXAgZW5jcnlwdGVkIC9ob21lIGRldmljZSIKICAgIHBseW1vdXRoIGFzay1mb3ItcGFzc3dvcmQgLS1jb21tYW5kPSJjcnlwdHNldHVwIGx1a3NPcGVuICRob21lZGV2IEVuY0hvbWUiCiAgICBob21lZGV2PS9kZXYvbWFwcGVyL0VuY0hvbWUKICBmaQoKICBtb3VudCAkbW91bnRvcHRzICRob21lZGV2IC9ob21lCiAgaWYgWyAtZCAvaG9tZS9ob21lIF07IHRoZW4gbW91bnQgLS1iaW5kIC9ob21lL2hvbWUgL2hvbWUgOyBmaQogIFsgLXggL3NiaW4vcmVzdG9yZWNvbiBdICYmIC9zYmluL3Jlc3RvcmVjb24gL2hvbWUKICBpZiBbIC1kIC9ob21lL2xpdmV1c2VyIF07IHRoZW4gVVNFUkFEREFSR1M9Ii1NIiA7IGZpCn0KCmZpbmRQZXJzaXN0ZW50SG9tZSgpIHsKICBmb3IgYXJnIGluICQoY2F0IC9wcm9jL2NtZGxpbmUpIDsgZG8KICAgIGlmIFsgIiR7YXJnIyNwZXJzaXN0ZW50aG9tZT19IiAhPSAiJHthcmd9IiBdOyB0aGVuCiAgICAgIGhvbWVkZXY9JHthcmcjI3BlcnNpc3RlbnRob21lPX0KICAgICAgcmV0dXJuCiAgICBmaQogIGRvbmUKfQoKaWYgc3Ryc3RyICIkKGNhdCAvcHJvYy9jbWRsaW5lKSIgcGVyc2lzdGVudGhvbWU9IDsgdGhlbgogIGZpbmRQZXJzaXN0ZW50SG9tZQplbGlmIFsgLWUgL3J1bi9pbml0cmFtZnMvbGl2ZS8ke2xpdmVkaXJ9L2hvbWUuaW1nIF07IHRoZW4KICBob21lZGV2PS9ydW4vaW5pdHJhbWZzL2xpdmUvJHtsaXZlZGlyfS9ob21lLmltZwpmaQoKaWYgISBzdHJzdHIgIiQoY2F0IC9wcm9jL2NtZGxpbmUpIiBub3BlcnNpc3RlbnRob21lICYmIFsgLW4gIiRob21lZGV2IiBdIDsgdGhlbgogIGFjdGlvbiAiTW91bnRpbmcgcGVyc2lzdGVudCAvaG9tZSIgbW91bnRQZXJzaXN0ZW50SG9tZQpmaQoKaWYgWyAtbiAiJGNvbmZpZ2RvbmUiIF07IHRoZW4KICBleGl0IDAKZmkKCiMgYWRkIGxpdmUgdXNlciB3aXRoIG5vIHBhc3N3ZAphY3Rpb24gIkFkZGluZyBsaXZlIHVzZXIiIHVzZXJhZGQgJFVTRVJB RERBUkdTIC1jICJMaXZlIFN5c3RlbSBVc2VyIiBsaXZldXNlcgpwYXNzd2QgLWQgbGl2ZXVzZXIgPiAvZGV2L251bGwKdXNlcm1vZCAtYUcgd2hlZWwgbGl2ZXVzZXIgPiAvZGV2L251bGwKCiMgUmVtb3ZlIHJvb3QgcGFzc3dvcmQgbG9jawpwYXNzd2QgLWQgcm9vdCA+IC9kZXYvbnVsbAoKIyBkb24ndCBzdGFydCBjcm9uL2F0CnN5c3RlbWN0bCAtLW5vLXJlbG9hZCBkaXNhYmxlIGNyb25kLnNlcnZpY2UgMj4gL2Rldi9udWxsIHx8IDoKc3lzdGVtY3RsIC0tbm8tcmVsb2FkIGRpc2FibGUgYXRkLnNlcnZpY2UgMj4gL2Rldi9udWxsIHx8IDoKc3lzdGVtY3RsIHN0b3AgY3JvbmQuc2VydmljZSAyPiAvZGV2L251bGwgfHwgOgpzeXN0ZW1jdGwgc3RvcCBhdGQuc2VydmljZSAyPiAvZGV2L251bGwgfHwgOgoKIyBEb24ndCBzeW5jIHRoZSBzeXN0ZW0gY2xvY2sgd2hlbiBydW5uaW5nIGxpdmUKc2VkIC1pICdzL3J0Y3N5bmMvLycgL2V0Yy9jaHJvbnkuY29uZgoKIyBNYXJrIHRoaW5ncyBhcyBjb25maWd1cmVkCnRvdWNoIC8ubGl2ZWltZy1jb25maWd1cmVkCgojIGFkZCBzdGF0aWMgaG9zdG5hbWUKZWNobyAibG9jYWxob3N0IiA+IC9ldGMvaG9zdG5hbWUKTElWRVNZU19FT0YKCmNobW9kIDc1NSAvZXRjL3JjLmQvaW5pdC5kL2xpdmVzeXMKCL3NiaW4vcmVzdG9yZWNvbiAvZXRjL3JjLmQvaW5pdC5kL2xpdmVzeXMgMj4vZGV2L251bGwgfHwgOgovc2Jpbi9jaGtjb25maWcgLS1hZGQgbGl2ZXN5cwoKIyBlbmFibGUgdG1wZnMgZm9yIC90bXAKc3lzdGVtY3RsIGVuYWJsZSB0bXAubW91bnQKCmNhdCA+PiAvZXRjL2ZzdGFiIDw8IEVPRgp2YXJ0bXAgICAvdmFyL3RtcCAgICB0bXBmcyAgIGRlZmF1bHRzICAgMCAgMApFT0YKCiMgUmVidWlsZCBSUE0gREIKcm0gLWYgL3Zhci9saWIvcnBtL19fZGIqCnJlbGVhc2V2ZXI9JChycG0gLXEgLS1xZiAnJXt2ZXJzaW9ufVxuJyAtLXdoYXRwcm92aWRlcyBzeXN0ZW0tcmVsZWFzZSAyPi9kZXYvbnVsbCB8fCBlY2hvICI4IikKYmFzZWFyY2g9JCh1bmFtZSAtaSkKcnBtIC0taW1wb3J0IC9ldGMvcGtpL3JwbS1ncGcvUlBNLUdQRy1LRVktQWxtYUxpbnV4IDI+L2Rldi9udWxsIHx8IDoKZWNobyAiUGFja2FnZXMgd2l0aGluIHRoaXMgTGl2ZUNEIgpycG0gLXFhIDI+L2Rldi9udWxsIHwgc29ydApycG0gLXFhIDI+L2Rldi9udWxsIHwgc29ydCA+IC90bXAvcGFja2FnZXMudHh0CgojIFBsYWNlIG1hbmlmZXN0ICsga2lja3N0YXJ0IG9uIGxpdmV1c2VyIGRlc2t0b3AKbWtkaXIgLXAgL2V0Yy9za2VsL0Rlc2t0b3AvSW5mb3NfSVNPCnJwbSAtcWEgMj4vZGV2L251bGwgfCBzb3J0ID4gL2V0Yy9za2VsL0Rlc2t0b3AvSW5mb3NfSVNPL3BhY2thZ2VzLnR4dAplY2hvICdBU0VBMjVETDFCQkZrRVNUend2TTA5TUx6QlpRekozT3lBdExDQXhVeUJDVEZwWlZTeGZRME5VSUVSSE5FUlBlbGRsVFVGVVNVUWxJeTB4TGxwQlZWUWxURVZDSlRreE5FUlBTMGxOTDBGQkxFRkVTRUZVVGxsRFR5QnlLMVF3TkRGT1Jrd3hURXRRUjFWQ1IxcG5ObFUxTmt4TVZVMVBPVGhiV1NraUt5a2lMU0JEU1NraUt5a2lLeWtOTGk0ck1qRXFLaXNyTnpFMUxERXRNVFlzT0RrMExqRWtJa2txTGpFdUxTQXpLUWt0SmpZdEwyRXhJa2xKUVZvb1VrMHBNRE15S2trcU1USXlPU0JIVUNVNU1pMTJORE53ZFhGbmEyMWxNMkV3VWtFMVNEQjZhVGMxWkdsdFptVlBZV2xKVHlBdExTMWhYMlZ6ZVd4S1NXWklTRXRLU3k1Q2VYWnNXR1o2ZFc1clpXbDBaM1ZzTkMxMFkyaHBibVJwWkdkM0luVm5TVG95T1M4UFBqSnVkMHRXYTJFek9XeHBXHNCaUlzRmlGcFdYZG5BbUpqRUNoTFNzc0pDRm5URVZDUWt0SEwwdE5URWRTSVVGT1JFVkZLMVF3TkVFeE5saEVkVlV4VWtGemRSbFFaRUZSVm5wRE1scElibkl4YzBGSFdEVXpWbVJhZURVeldHRklOalJUTmpoaFJFeHRZekZrVHk0eU9Ib3BPak0zTjJ3Nk9uTTJkazVyZEd0MU0wcDVlakF4ZFRWWFUybENSRXRKUlVWVU9ERlhZVmRFTm5GVWJHeHFia3RQVlZaVVZVOVhWM2hBTXpBdi9RPT0nIHwgYmFzZTY0IC1kID4gL2V0Yy9za2VsL0Rlc2t0b3AvSW5mb3NfSVNPL2FsbWFsaXZlLXYxLWFsbWE4LmtzCmNobW9kIDQ0NCAvZXRjL3NrZWwvRGVza3RvcC9JbmZvc19JU08vcGFja2FnZXMudHh0IC9ldGMvc2tlbC9EZXNrdG9wL0luZm9zX0lTTy9hbG1hbGl2ZS12MS1hbG1hOC5rcwoKcm0gLWYgL3Zhci9saWIvcnBtL19fZGIqCgojIFJlbW92ZSByYW5kb20tc2VlZApybSAtZiAvdmFyL2xpYi9zeXN0ZW1kL3JhbmRvbS1zZWVkCgojIFJlbW92ZSByZXNjdWUga2VybmVsIGFuZCBpbWFnZSB0byBzYXZlIHNwYWNlCnJtIC1mIC9ib290LwotcmVzY3VlKgoKIyBTZXQgdXAgYXV0by1sb2dpbiB3aXRoIGxpZ2h0ZG0KaWYgWyAtZiAvZXRjL2xpZ2h0ZG0vbGlnaHRkbS5jb25mIF07IHRoZW4KICAgIHNlZCAtaSAncy9eI2F1dG9sb2dpbi11c2VyPS9hdXRvbG9naW4tdXNlcj1saXZldXNlci8nIC9ldGMvbGlnaHRkbS9saWdodGRtLmNvbmYKICAgIHNlZCAtaSAncy9eI2F1dG9sb2dpbi11c2VyLXRpbWVvdXQ9LiovYXV0b2xvZ2luLXVzZXItdGltZW91dD0wLycgL2V0Yy9saWdodGRtL2xpZ2h0ZG0uY29uZgogICAgIyBEaXNhYmxlIGd1ZXN0IGxvZ2luIGFuZCBtYW51YWwgbG9naW4gcHJvbXB0CiAgICBzZWQgLWkgJ3MvXiNhbGxvdy1ndWVzdD0vYWxsb3ctZ3Vlc3Q9ZmFsc2UvJyAvZXRjL2xpZ2h0ZG0vbGlnaHRkbS5jb25mCiAgICBzZWQgLWkgJ3MvXiNhdXRvbG9naW4tZ3Vlc3Q9L2F1dG9sb2dpbi1ndWVzdD1mYWxzZS8nIC9ldGMvbGlnaHRkbS9saWdodGRtLmNvbmYKZmkKCiMgRGlzYWJsZSBHTk9NRSBTb2Z0d2FyZSBpZiBpbnN0YWxsZWQKaWYgWyAtZiAvZXRjL3hkZy9hdXRvc3RhcnQvZ25vbWUtc29mdHdhcmUtc2VydmljZS5kZXNrdG9wIF07IHRoZW4KICAgIHJtIC1mIC9ldGMveGRnL2F1dG9zdGFydC9nbm9tZS1zb2Z0d2FyZS1zZXJ2aWNlLmRlc2t0b3AKZmkKCiMgUmVtb3ZlIHVud2FudGVkIG1lbnUgZW50cmllcwpybSAtZiAvdXNyL3NoYXJlL2FwcGxpY2F0aW9ucy90aHVuYXItYnVsay1yZW5hbWUuZGVza3RvcApybSAtZiAvdXNyL3NoYXJlL2FwcGxpY2F0aW9ucy90aHVuYXItc2V0dGluZ3MuZGVza3RvcAoKcnBtIC1lIC0tbm9kZXBzIHhmY2U0LXNjcmVlbnNhdmVyIHhmY2U0LXBvd2VyLW1hbmFnZXIgMj4vZGV2L251bGwgfHwgOgoKIyBEaXNhYmxlIHNjcmVlbiBsb2NraW5nIGdsb2JhbGx5Cm1rZGlyIC1wIC9ldGMveGRnL3hmY2U0L3hmY29uZi94ZmNlLXBlcmNoYW5uZWwteG1sCmNhdCA+IC9ldGMveGRnL3hmY2U0L3hmY29uZi94ZmNlLXBlcmNoYW5uZWwteG1sL3hmY2U0LXNlc3Npb24ueG1sIDw8IFNFU1NJT05FT0YKPD94bWwgdmVyc2lvbj0iMS4wIiBlbmNvZGluZz0iVVRGLTgiPz4KPGNoYW5uZWwgbmFtZT0ieGZjZTQtc2Vzc2lvbiIgdmVyc2lvbj0iMS4wIj4KICA8cHJvcGVydHkgbmFtZT0iZ2VuZXJhbCIgdHlwZT0iZW1wdHkiPgogICAgPHByb3BlcnR5IG5hbWU9IkxvY2tDb21tYW5kIiB0eXBlPSJzdHJpbmciIHZhbHVlPSIiLz4KICA8L3Byb3BlcnR5Pgo8L2NoYW5uZWw+ClNFU1NJT05FT0YKCmNhdCA+IC9ldGMveGRnL3hmY2U0L3hmY29uZi94ZmNlLXBlcmNoYW5uZWwteG1sL3hmY2U0LXBvd2VyLW1hbmFnZXIueG1sIDw8IFBPV0VSRU9GCjw/eG1sIHZlcnNpb249IjEuMCIgZW5jb2Rpbmc9IlVURi04Ij8+CjxjaGFubmVsIG5hbWU9InhmY2U0LXBvd2VyLW1hbmFnZXIiIHZlcnNpb249IjEuMCI+CiAgPHByb3BlcnR5IG5hbWU9InhmY2U0LXBvd2VyLW1hbmFnZXIiIHR5cGU9ImVtcHR5Ij4KICAgIDxwcm9wZXJ0eSBuYW1lPSJsb2NrLXNjcmVlbi1zdXNwZW5kLWhpYmVybmF0ZSIgdHlwZT0iYm9vbCIgdmFsdWU9ImZhbHNlIi8+CiAgPC9wcm9wZXJ0eT4KPC9jaGFubmVsPgpQT1dFUkVPRgoKIyBSZW1vdmUgcGFja2FnZXMgdGhhdCBjYW4ndCBiZSBzYWZlbHkgZXhjbHVkZWQgaW4gJXBhY2thZ2VzCnJwbSAtZSAtLW5vZGVwcyBibHVleiBnbm9tZS1ibHVldG9vdGggYmx1ZXotb2JleGQgMj4vZGV2L251bGwgfHwgOgpycG0gLWUgLS1ub2RlcHMgY3VwcyBjdXBzLWxpYnMgY3Vwcy1wZGYgMj4vZGV2L251bGwgfHwgOgpycG0gLWUgLS1ub2RlcHMgYXZhaGkgYXZhaGktYXV0b2lwZCAyPi9kZXYvbnVsbCB8fCA6CnJwbSAtZSAtLW5vZGVwcyBzcGVlY2gtZGlzcGF0Y2hlciBzcGVlY2gtZGlzcGF0Y2hlci1lc3BlYWstbmcgMj4vZGV2L251bGwgfHwgOgpycG0gLWUgLS1ub2RlcHMgZ25vbWUtdG91ciAyPi9kZXYvbnVsbCB8fCA6CnJwbSAtZSAtLW5vZGVwcyBQYWNrYWdlS2l0IDI+L2Rldi9udWxsIHx8IDoKcnBtIC1lIC0tbm9kZXBzIGdvb2dsZS1ub3RvLXNhbnMtY2prLXR0Yy1mb250cyBnb29nbGUtbm90by1zZXJpZi1jamsdHRjLWZvbnRzIDI+L2Rldi9udWxsIHx8IDoKcnBtIC1lIC0tbm9kZXBzIGtleGVjLXRvb2xzIDI+L2Rldi9udWxsIHx8IDoKcnBtIC1lIC0tbm9kZXBzIE1vZGVtTWFuYWdlci1nc20gMj4vZGV2L251bGwgfHwgOgoKIyBNYXNrIHVubmVjZXNzYXJ5IHNlcnZpY2VzCnN5c3RlbWN0bCBtYXNrIE5ldHdvcmtNYW5hZ2VyLXdhaXQtb25saW5lLnNlcnZpY2UgMj4vZGV2L251bGwgfHwgOgpzeXN0ZW1jdGwgbWFzayBydGtpdC1kYWVtb24uc2VydmljZSAyPi9kZXYvbnVsbCB8fCA6CnN5c3RlbWN0bCBtYXNrIHVwb3dlci5zZXJ2aWNlIDI+L2Rldi9udWxsIHx8IDoKc3lzdGVtY3RsIG1hc2sgZ3NzcHJveHkuc2VydmljZSAyPi9kZXYvbnVsbCB8fCA6CnN5c3RlbWN0bCBtYXNrIHBjc2NkLnNlcnZpY2UgMj4vZGV2L251bGwgfHwgOgoKIyBOb3RlOiBhY2NvdW50cy1kYWVtb24gTk9UIG1hc2tlZCAobmVlZGVkIGZvciBsaWdodGRtIGF1dG9sb2dpbikKCiMgRGlzYWJsZSBYZndtNCBjb21wb3NpdGluZyAoZml4ZXMgdGVybWluYWwgaW5wdXQgbGFnKQpta2RpciAtcCAvZXRjL3hkZy94ZmNlNC94ZmNvbmYveGZjZS1wZXJjaGFubmVsLXhtbApjYXQgPiAvZXRjL3hkZy94ZmNlNC94ZmNvbmYveGZjZS1wZXJjaGFubmVsLXhtbC94ZndtNC54bWwgPDwgWEZXTTRFT0YKPD94bWwgdmVyc2lvbj0iMS4wIiBlbmNvZGluZz0iVVRGLTgiPz4KPGNoYW5uZWwgbmFtZT0ieGZ3bTQiIHZlcnNpb249IjEuMCI+CiAgPHByb3BlcnR5IG5hbWU9ImdlbmVyYWwiIHR5cGU9ImVtcHR5Ij4KICAgIDxwcm9wZXJ0eSBuYW1lPSJ1c2VfY29tcG9zaXRpbmciIHR5cGU9ImJvb2wiIHZhbHVlPSJmYWxzZSIvPgogICAgPHByb3BlcnR5IG5hbWU9InZibGFua19tb2RlIiB0eXBlPSJzdHJpbmciIHZhbHVlPSJvZmYiLz4KICA8L3Byb3BlcnR5Pgo8L2NoYW5uZWw+ClhGV000RU9GCgojIEtlcm5lbCBwZXJmb3JtYW5jZSB0d2Vha3MKY2F0ID4gL2V0Yy9zeXNjdGwuZC85MC1saXZlLXBlcmZvcm1hbmNlLmNvbmYgPDwgU1lTQ1RMRU9GCnZtLnN3YXBwaW5lc3M9MTAKdm0udmZzX2NhY2hlX3ByZXNzdXJlPTUwClNZU0NUTEVPRgoKIyB6cmFtIHN3YXAgKGF1dG8tc2l6ZWQ6IDUwJSBSQU0pCmNhdCA+IC9ldGMvbW9kdWxlcy1sb2FkLmQvenJhbS5jb25mIDw8IFpFT0YKenJhbQpaRU9GCmNhdCA+IC9ldGMvc3lzdGVtZC9zeXN0ZW0venJhbS5zZXJ2aWNlIDw8ICdaRU9GJwpbVW5pdF0KRGVzY3JpcHRpb249enJhbSBzd2FwIChhdXRvLXNpemVkKQpEZWZhdWx0RGVwZW5kZW5jaWVzPW5vCkFmdGVyPWRldi16cmFtMC5kZXZpY2UKQmVmb3JlPXN3YXAudGFyZ2V0CgpbU2VydmljZV0KVHlwZT1vbmVzaG90ClJlbWFpbkFmdGVyRXhpdD15ZXMKRXhlY1N0YXJ0PS9iaW4vc2ggLWMgJ2VjaG8gJCgkKGdyZXAgTWVtVG90YWwgL3Byb2MvbWVtaW5mbyB8IGF3ayAie3ByaW50IFwkMn0iKSAvIDIpSyA+IC9zeXMvYmxvY2svenJhbTAvZGlza3NpemUgMj4vZGV2L251bGwnCkV4ZWNTdGFydD0vdXNyL3NiaW4vbWtz d2FwIC9kZXYvenJhbTAKRXhlY1N0YXJ0PS91c3Ivc2Jpbi9zd2Fwb24gLXAgMTAwIC9kZXYvenJhbTAKCltJbnN0YWxsXQpXYW50ZWR CeT1tdWx0aS11c2VyLnRhcmdldApaRU9GCnN5c3RlbWN0bCBlbmFibGUgenJhbS5zZXJ2aWNlIDI+L2Rldi9udWxsIHx8IDoKCiMgRnJlbmNoIGtleWJvYXJkIGZvciBYMTEKbWtkaXIgLXAgL2V0Yy9YMTEveG9yZy5jb25mLmQKY2F0ID4gL2V0Yy9YMTEveG9yZy5jb25mLmQvMDAta2V5Ym9hcmQuY29uZiA8PCB YRU9GU2VjdGlvbiAiSW5wdXRDbGFzcyIKICAgIElkZW50aWZpZXIgInN5c3RlbS1rZXlib2FyZCIKICAgIE1hdGNoSXNLZXlib2FyZ CAib24iCiAgICBPcHRpb24gIlhrYkxheW91dCIgImZyIgogICAgT3B0aW9uICJYa2JWYXJpYW50IiAib3NzIgpFbmRTZWN0aW9uClhFT0YKCiMgRnJlbmNoIGxvY2FsZQplY2hvICdMQU5HPWZyX0ZSLlVURi04JyA+IC9ldGMvbG9jYWxlLmNvbmYKZWNobyAnS0 VZTUFQPWZyJyA+IC9ldGMvdmNvbnNvbGUuY29uZgoKZWNobyAnRmlsZSBjcmVhdGVkIGJ5IGtpY2tzdGFydC4nIHwgdGVlIC9ldGMvLnVwZGF0ZWQgPiAvdmFyLy51cGRhdGVkCiVlbmQK' | base64 -d > /etc/skel/Desktop/Infos_ISO/almalive-v1-alma8.ks
chmod 444 /etc/skel/Desktop/Infos_ISO/packages.txt /etc/skel/Desktop/Infos_ISO/almalive-v1-alma8.ks

rm -f /var/lib/rpm/__db*

# Remove random-seed
rm -f /var/lib/systemd/random-seed

# Remove rescue kernel and image to save space
rm -f /boot/*-rescue*

# Set up auto-login with lightdm
if [ -f /etc/lightdm/lightdm.conf ]; then
    sed -i 's/^#autologin-user=/autologin-user=liveuser/' /etc/lightdm/lightdm.conf
    sed -i 's/^#autologin-user-timeout=.*/autologin-user-timeout=0/' /etc/lightdm/lightdm.conf
    # Disable guest login and manual login prompt
    sed -i 's/^#allow-guest=/allow-guest=false/' /etc/lightdm/lightdm.conf
    sed -i 's/^#autologin-guest=/autologin-guest=false/' /etc/lightdm/lightdm.conf
fi

# Disable GNOME Software if installed
if [ -f /etc/xdg/autostart/gnome-software-service.desktop ]; then
    rm -f /etc/xdg/autostart/gnome-software-service.desktop
fi

# Remove unwanted menu entries
rm -f /usr/share/applications/thunar-bulk-rename.desktop
rm -f /usr/share/applications/thunar-settings.desktop

rpm -e --nodeps xfce4-screensaver xfce4-power-manager 2>/dev/null || :

# Disable screen locking globally
mkdir -p /etc/xdg/xfce4/xfconf/xfce-perchannel-xml
cat > /etc/xdg/xfce4/xfconf/xfce-perchannel-xml/xfce4-session.xml << SESSIONEOF
<?xml version="1.0" encoding="UTF-8"?>
<channel name="xfce4-session" version="1.0">
  <property name="general" type="empty">
    <property name="LockCommand" type="string" value=""/>
  </property>
</channel>
SESSIONEOF

cat > /etc/xdg/xfce4/xfconf/xfce-perchannel-xml/xfce4-power-manager.xml << POWEREOF
<?xml version="1.0" encoding="UTF-8"?>
<channel name="xfce4-power-manager" version="1.0">
  <property name="xfce4-power-manager" type="empty">
    <property name="lock-screen-suspend-hibernate" type="bool" value="false"/>
  </property>
</channel>
POWEREOF

# Remove packages that can't be safely excluded in %packages
rpm -e --nodeps bluez gnome-bluetooth bluez-obexd 2>/dev/null || :
rpm -e --nodeps cups cups-libs cups-pdf 2>/dev/null || :
rpm -e --nodeps avahi avahi-autoipd 2>/dev/null || :
rpm -e --nodeps speech-dispatcher speech-dispatcher-espeak-ng 2>/dev/null || :
rpm -e --nodeps gnome-tour 2>/dev/null || :
rpm -e --nodeps PackageKit 2>/dev/null || :
rpm -e --nodeps google-noto-sans-cjk-ttc-fonts google-noto-serif-cjk-ttc-fonts 2>/dev/null || :
rpm -e --nodeps kexec-tools 2>/dev/null || :
rpm -e --nodeps ModemManager-gsm 2>/dev/null || :

# Mask unnecessary services
systemctl mask NetworkManager-wait-online.service 2>/dev/null || :
# NOTE: accounts-daemon NOT masked (needed for lightdm autologin)
systemctl mask rtkit-daemon.service 2>/dev/null || :
systemctl mask upower.service 2>/dev/null || :
systemctl mask gssproxy.service 2>/dev/null || :
systemctl mask pcscd.service 2>/dev/null || :

# Disable Xfwm4 compositing (fixes terminal input lag)
mkdir -p /etc/xdg/xfce4/xfconf/xfce-perchannel-xml
cat > /etc/xdg/xfce4/xfconf/xfce-perchannel-xml/xfwm4.xml << XFWM4EOF
<?xml version="1.0" encoding="UTF-8"?>
<channel name="xfwm4" version="1.0">
  <property name="general" type="empty">
    <property name="use_compositing" type="bool" value="false"/>
    <property name="vblank_mode" type="string" value="off"/>
  </property>
</channel>
XFWM4EOF

# Kernel performance tweaks
cat > /etc/sysctl.d/90-live-performance.conf << SYSCTLEOF
vm.swappiness=10
vm.vfs_cache_pressure=50
SYSCTLEOF

# zram swap (auto-sized: 50% RAM)
cat > /etc/modules-load.d/zram.conf << ZEOF
zram
ZEOF
cat > /etc/systemd/system/zram.service << 'ZEOF'
[Unit]
Description=zram swap (auto-sized)
DefaultDependencies=no
After=dev-zram0.device
Before=swap.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/bin/sh -c 'echo $(($(grep MemTotal /proc/meminfo | awk "{print \$2}") / 2))K > /sys/block/zram0/disksize 2>/dev/null'
ExecStart=/usr/sbin/mkswap /dev/zram0
ExecStart=/usr/sbin/swapon -p 100 /dev/zram0

[Install]
WantedBy=multi-user.target
ZEOF
systemctl enable zram.service 2>/dev/null || :

# French keyboard for X11
mkdir -p /etc/X11/xorg.conf.d
cat > /etc/X11/xorg.conf.d/00-keyboard.conf << XEOF
Section "InputClass"
    Identifier "system-keyboard"
    MatchIsKeyboard "on"
    Option "XkbLayout" "fr"
    Option "XkbVariant" "oss"
EndSection
XEOF

# French locale
echo 'LANG=fr_FR.UTF-8' > /etc/locale.conf
echo 'KEYMAP=fr' > /etc/vconsole.conf

echo 'File created by kickstart.' | tee /etc/.updated > /var/.updated
%end
