# Guide de build — ISO AlmaLinux 8 Live Custom

Ce document décrit le processus complet de construction d'une ISO AlmaLinux 8 Live bootable, avec GNOME, Firefox, PuTTY, monitoring système, et sécurisation DGA/SOC.

## Table des matières

1. [Vue d'ensemble](#vue-densemble)
2. [Prérequis](#prérequis)
3. [Build rapide (une commande)](#build-rapide-une-commande)
4. [Processus de build détaillé](#processus-de-build-détaillé)
5. [Le fichier Kickstart expliqué](#le-fichier-kickstart-expliqué)
6. [Features de l'ISO](#features-de-liso)
7. [Tests et vérifications](#tests-et-vérifications)
8. [Déploiement sur cible](#déploiement-sur-cible)
9. [Troubleshooting](#troubleshooting)
10. [Historique des versions](#historique-des-versions)

---

## Vue d'ensemble

Ce projet produit une ISO **AlmaLinux 8 Live** (non-persistante) destinée à un usage sécurisé sans disque dur. L'ISO est construite avec `livemedia-creator` (lorax) sur une machine AlmaLinux 8.10+.

**Cas d'usage** : Station de travail éphémère bootée en RAM, sans persistance, pour garantir l'étanchéité entre réseaux de classification différente (SOC/DGA).

**Dernière version stable** : v30 (2026-05-21)

**Fichiers clés du projet** :

| Fichier | Rôle |
|---------|------|
| `almalive-v26.ks` | Kickstart de référence (v26+ inclut les patches v30) |
| `build_iso.sh` | Script de build auto-suffisant (deps + patches + livemedia-creator) |
| `lorax-custom/` | Templates GRUB2/syslinux custom (menu FR + toram) |
| `AlmaLinux-8-Live-Custom-v30.iso` | Dernière ISO produite (1.7 GB, bootable) |

---

## Prérequis

### Machine de build

- **OS** : AlmaLinux 8.10 (x86_64)
- **Espace disque** : ~8 GB libre (l'ISO fait 1.7 GB, `/tmp` stocke les artefacts)
- **RAM** : 4 GB minimum
- **Accès root** obligatoire (`livemedia-creator` nécessite les droits root et les namespaces)

### Packages requis

```bash
dnf install -y lorax anaconda pykickstart genisoimage isomd5sum \
    squashfs-tools systemd dracut-live
```

Le script `build_iso.sh` les installe automatiquement.

### Python 3.6 (AlmaLinux 8)

AlmaLinux 8 utilise Python 3.6. Particularités :
- L'exécutable système est `/usr/libexec/platform-python` (pas `python3` dans le PATH par défaut)
- `http.server` n'a PAS de flag `--directory` → utiliser `cd /path && python -m http.server PORT`
- `systemd-run` n'a PAS de flag `--working-directory` → wrapper avec `sh -c "cd /path && command"`

---

## Build rapide (une commande)

Si la machine de build est prête :

```bash
sudo ./build_iso.sh
```

Ce script (124 lignes) fait tout :
1. Installe les dépendances
2. Applique les patches (lorax, anaconda, blivet)
3. Déploie les templates GRUB/syslinux custom
4. Déploie le kickstart
5. Lance `livemedia-creator`
6. Place l'ISO dans `/tmp/live-build-out/`

**Durée** : ~15-25 minutes selon la machine et la bande passante.

---

## Processus de build détaillé

### Étape 1 — Installation des dépendances

```bash
dnf install -y lorax anaconda pykickstart genisoimage isomd5sum \
    squashfs-tools systemd dracut-live
```

Vérification :
```bash
rpm -q lorax anaconda pykickstart
```

### Étape 2 — Patches obligatoires

Ces patches corrigent des bugs bloquants sur AlmaLinux 8.

#### 2a. Retrait du flag `--debug` dans DRACUT_DEFAULT

**Fichier** : `/usr/lib/python3.6/site-packages/pylorax/creator.py`

```python
# AVANT (ligne DRACUT_DEFAULT) :
"--omit", "plymouth", "--no-hostonly", "--debug", "--no-early-microcode"
# APRES :
"--omit", "plymouth", "--no-hostonly", "--no-early-microcode"
```

**Problème** : `--debug` génère ~500K lignes de log par initrd, sature journald I/O, tue dbus-daemon puis NetworkManager → la VM de build perd le réseau pendant `mksquashfs`.

#### 2b. fsck discard non-bloquant

```bash
sed -i 's/raise FSError("umount of %s failed (%d)" % (mountpoint, rc))/if rc != 32: raise FSError("umount of %s failed (%d)" % (mountpoint, rc))/' \
  /usr/lib/python3.6/site-packages/blivet/formats/fs.py
```

Sur certains kernels/XFS, le TRIM/discard sur les loop devices échoue. Ce patch rend l'erreur non-bloquante (`log.warning` au lieu de `log.error` + `return False`).

#### 2c. RHSM DBus observer (Anaconda)

```bash
sed -i 's/raise DBusObserverError("The RHSM DBus API is not available.")/return None/' \
  /usr/lib64/python3.6/site-packages/pyanaconda/modules/subscription/rhsm_observer.py
```

Sans ce patch, Anaconda lève une exception si le service RHSM n'est pas disponible (ce qui est le cas dans un build hors connexion Red Hat).

### Étape 3 — Déploiement des templates Lorax

```bash
cp -r ./lorax-custom/live /tmp/lorax-custom/
```

Les templates custom (`live/x86.tmpl`, `live/config_files/x86/grub2-efi.cfg`, `live/config_files/x86/isolinux.cfg`) surchargent les templates par défaut de `/usr/share/lorax/templates.d/99-generic/`.

Les modifications apportées :
- Entrée de menu **toram** en français dans GRUB et syslinux
- `hostname=livecd-dga` passé sur la ligne de commande kernel
- Menu Troubleshooting avec option "basic graphics mode"

### Étape 4 — Déploiement du Kickstart

```bash
KS=/tmp/almalive-v30.ks
cp almalive-v26.ks $KS
chmod 644 $KS
```

### Étape 5 — Lancement de livemedia-creator

```bash
unshare --mount --propagation private -- \
  livemedia-creator \
    --make-iso \
    --iso-only \
    --iso-name AlmaLinux-8-Live-Custom-v30.iso \
    --no-virt \
    --ks /tmp/almalive-v30.ks \
    --resultdir /tmp/live-build-v30-out \
    --project AlmaLive8Custom \
    --releasever 8 \
    --nomacboot \
    --lorax-templates /tmp/lorax-custom \
    --compression xz
```

**Points importants** :

- **`unshare --mount --propagation private`** : Obligatoire. Sans cela, les montages internes de `livemedia-creator` se propagent et polluent le système hôte.
- **`--no-virt`** : Build sans VM (utilise les namespaces directement). Plus rapide mais nécessite un kernel compatible.
- **`--compression xz`** : Obligatoire sur AlmaLinux 8. `squashfs-tools` 4.3 ne supporte PAS `zstd`.
- **`--nomacboot`** : Évite la construction du support Mac (inutile pour notre usage).

### Étape 6 — Résultat

```bash
ls -lh /tmp/live-build-out/AlmaLinux-8-Live-Custom-v30.iso
# -rw-r--r--. 1 root root 1.7G May 21 22:18 AlmaLinux-8-Live-Custom-v30.iso
```

---

## Le fichier Kickstart expliqué

### Structure générale

```
%packages        → Liste des RPM à installer
%post            → Script shell exécuté après l'installation des packages
  livesys        → Script d'init qui s'exécute au premier boot
  nettoyage      → Suppression des packages inutiles
  configuration  → Auto-login, locale FR, sécurité, etc.
%end
```

### %packages — Sélection des groupes et paquets

| Groupe/Paquet | Justification |
|---------------|---------------|
| `@core` | Base minimale |
| `@Xfce` | Environnement de bureau (avec PulseAudio) |
| `@networkmanager-submodules` | Support réseau complet |
| `@fonts` | Polices de base |
| `firefox` | Navigateur web |
| `putty` | Client SSH/Serial (usage DGA) |
| `gnome-shell-extension-systemMonitor` | Monitoring CPU/RAM/Net/Disk dans la barre |
| `adwaita-icon-theme` | Icônes GTK correctes (process-stop, etc.) |
| `dracut-live` | Support Live ISO |
| `syslinux`, `grub2`, `grub2-efi` | Bootloaders BIOS + UEFI |
| `lightdm` | Display manager pour auto-login |
| `zenity` | Dialogues GTK pour les popups |
| `glibc-langpack-fr` | Locale française |

Exclusions notables : `-@dial-up`, `-@input-methods`, `-@standard` (allège l'ISO).

### %post — Script de post-installation

Le script `%post` fait plusieurs choses critiques :

#### Script livesys (init au premier boot)

```bash
cat > /etc/rc.d/init.d/livesys << 'LIVESYS_EOF'
```

Ce script s'exécute au premier boot (priority 00 dans chkconfig). Il :
1. Crée l'utilisateur `liveuser` sans mot de passe + groupes `wheel,dialout`
2. Débloque le compte root
3. Désactive cron/at
4. Désactive la synchro horloge chrony
5. Configure le hostname `livecd-dga` (echo + hostnamectl)

#### Auto-login lightdm

```bash
cat > /etc/lightdm/lightdm.conf.d/99-autologin.conf << LIGHTDMOEOF
[Seat:*]
autologin-user=liveuser
autologin-user-timeout=0
allow-guest=false
autologin-guest=false
user-session=gnome
LIGHTDMOEOF
```

#### Extension GNOME System Monitor (v25 validée)

L'extension `extension.js` est déployée en base64. Elle fournit 4 graphiques dans la barre GNOME :
- **CPU** : usage total (%)
- **RAM** : mémoire utilisée (MemAvailable depuis /proc/meminfo)
- **Net** : débit réseau (KB/s, auto-détection de l'interface)
- **Disk** : I/O disque (lecture/écriture en KB/s)

#### Détection disque dur (sécurité DGA/SOC)

Un script `/usr/local/bin/check-disks.sh` s'exécute au démarrage (via `/etc/xdg/autostart/`). Il :
1. Détecte les disques internes via `lsblk` (exclut USB)
2. Si un disque est trouvé → affiche un écran rouge bloquant
3. Compte à rebours de 10 secondes → `systemctl poweroff`
4. Clic n'importe où → shutdown immédiat

#### Dracut auto-toram

Le module `99auto-toram` (hook pre-mount priority 01) :
- Si RAM >= 4 Go ET pas de `rd.live.ram` déjà forcé → active automatiquement `rd.live.ram`
- Si RAM < 4 Go → démarrage normal sans toram

#### Autres configurations

- **WiFi + Bluetooth désactivés** (modprobe.d blacklist + NetworkManager conf)
- **Écran de verrouillage désactivé** (xfce4-session LockCommand vide)
- **Composition désactivée** (xfwm4 compositing off → corrige le lag terminal)
- **Clavier FR** (layouts X11 + vconsole)
- **Locale FR** (LANG=fr_FR.UTF-8)
- **Kernel tuning** (vm.swappiness=1, vm.vfs_cache_pressure=50)
- **ZRAM swap** (taille = 50% RAM, priorité 100)
- **Nettoyage** : suppression de bluetooth, cups, avahi, PackageKit, etc.

---

## Features de l'ISO

### Au boot

- Menu GRUB/syslinux **bilingue** (français/anglais)
- Choix : démarrage normal, **toram** (chargement complet en RAM), check du média
- Auto-détection RAM ≥ 4 Go → activation automatique de toram

### Au démarrage de la session

1. **Check disque dur** — popup rouge bloquant si disque interne détecté
2. **Popup mode de boot** — indique si LIVE (toram) ou CD/USB (lent)
3. **Auto-login** liveuser via lightdm
4. **Barre GNOME** avec 4 graphiques système (CPU/RAM/Net/Disk)

### Applications disponibles

| Catégorie | Applications |
|-----------|--------------|
| **Navigateur** | Firefox |
| **SSH/Serial** | PuTTY, minicom, openssh-clients |
| **Diagnostic** | nmap-ncat, bind-utils, mtr, curl, wget, tcpdump, mtr, rsync |
| **Édition** | Nano, vim-minimal, mousepad |
| **Système** | tmux, htop, usbutils, pciutils, file-roller |

### Sécurité

- Pas de persistance (live pur)
- Détection disque dur avec arrêt forcé
- WiFi/Bluetooth désactivés au niveau kernel
- Firewall désactivé (usage interne), SELinux disabled
- Pas de mot de passe root/liveuser (ISO non-persistante)

---

## Tests et vérifications

Après le build, vérifier les points suivants :

### Test boot (QEMU ou machine physique)

```bash
qemu-system-x86_64 -m 4096 -cdrom AlmaLinux-8-Live-Custom-v30.iso -boot d
```

### Checklist de validation

- [ ] **Boot BIOS** : L'ISO boote en mode Legacy/BIOS
- [ ] **Boot UEFI** : L'ISO boote en mode UEFI
- [ ] **toram BIOS** : L'entrée "toram" fonctionne, `rd.live.ram` activé
- [ ] **toram UEFI** : Idem en UEFI
- [ ] **Auto-login** : liveuser est connecté automatiquement
- [ ] **Hostname** : `hostname` retourne `livecd-dga`
- [ ] **Clavier FR** : La disposition clavier est AZERTY
- [ ] **PuTTY Serial** : liveuser a accès à `/dev/ttyUSB0` (groupe dialout)
- [ ] **System Monitor** : Les 4 graphiques s'affichent dans la barre GNOME
- [ ] **Popup mode de boot** : Apparaît au démarrage
- [ ] **Check disque** : Si pas de disque interne → pas de popup rouge
- [ ] **Icône process-stop** : L'icône "sens interdit" a la barre horizontale
- [ ] **Pas de session chooser** : Pas d'écran de choix de session lightdm
- [ ] **WiFi désactivé** : `nmcli radio wifi` retourne `disabled`
- [ ] **ZRAM actif** : `swapon --show` montre `/dev/zram0`

---

## Déploiement sur cible

### Méthode 1 — Clé USB (recommandé)

```bash
dd if=AlmaLinux-8-Live-Custom-v30.iso of=/dev/sdX bs=4M status=progress
sync
```

### Méthode 2 — Déploiement via SSH (build → cible)

Utiliser `SSH_ASKPASS` + `setsid` (pas de TTY interactif) :

```python
with open('/tmp/ssh_pass.sh', 'w') as f:
    f.write('#!/bin/sh\necho PASSWORD')
os.chmod('/tmp/ssh_pass.sh', 0o755)

env = os.environ.copy()
env['SSH_ASKPASS'] = '/tmp/ssh_pass.sh'
env['DISPLAY'] = ':0'

subprocess.run(
    ['setsid', 'ssh', '-o', 'StrictHostKeyChecking=no',
     '-o', 'PreferredAuthentications=password',
     '-o', 'PubkeyAuthentication=no',
     'user@host', 'command'],
    env=env, ...
)
```

**Pourquoi** : `/dev/tty` n'existe pas dans les subprocess sans terminal réel. `SSH_ASKPASS` est le fallback quand `DISPLAY` est set ET qu'il n'y a pas de TTY contrôleur. `setsid` garantit cette condition.

**Transfert binaire propre** : Sans `-tt` (pas de PTY distant), le flux binaire est propre → idéal pour `cat` d'un fichier binaire via SSH.

### Méthode 3 — Service systemd pour builds automatisés

```ini
# /etc/systemd/system/build-v30.service
[Unit]
Description=Build AlmaLinux 8 Live ISO v30
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
WorkingDirectory=/tmp
ExecStart=/usr/bin/unshare --mount --propagation private -- \
  /usr/sbin/livemedia-creator \
    --make-iso --iso-only \
    --iso-name AlmaLinux-8-Live-Custom-v30.iso \
    --no-virt --ks /tmp/almalive-v30.ks \
    --resultdir /tmp/live-build-v30-out \
    --project AlmaLive8Custom --releasever 8 \
    --nomacboot --lorax-templates /tmp/lorax-custom \
    --compression xz
StandardOutput=journal
StandardError=journal
RemainAfterExit=yes
```

---

## Troubleshooting

### "No route to host" pendant mksquashfs

**Cause** : DRACUT `--debug` sature journald I/O → NetworkManager meurt.

**Fix** : Retirer `--debug` de `DRACUT_DEFAULT` dans `pylorax/creator.py` (voir [Étape 2a](#2a-retrait-du-flag---debug-dans-dracut_default)).

### "umount failed (32)" erreur non-bloquante

**Cause** : Le device est encore busy (EBUSY) au moment du umount dans le namespace.

**Fix** : Patché dans build_iso.sh étape 2b (accepte rc=32, refuse les autres erreurs).

### Compression zstd échoue

**Symptôme** : Échec au moment du mksquashfs.

**Cause** : `squashfs-tools` 4.3 sur AlmaLinux 8 ne supporte PAS `zstd`.

**Fix** : Toujours utiliser `--compression xz` dans livemedia-creator.

### SSH_ASKPASS : "can't open /dev/tty"

**Symptôme** : `debug1: read_passphrase: can't open /dev/tty: No such device or address`

**Cause** : SSH tente d'ouvrir `/dev/tty` pour lire le password.

**Fix** : Utiliser `SSH_ASKPASS` avec `setsid` (voir [Déploiement sur cible](#méthode-2--déploiement-via-ssh-build--cible)).

### Hostname = localhost après boot

**Symptôme** : `hostname` retourne `localhost` alors que `/etc/hostname` contient `livecd-dga`.

**Cause** : systemd-hostnamed lit `/etc/hostname` (qui contient `localhost` par défaut dans le squashfs) avant que livesys ne le modifie.

**Fix** : Ajouter `hostnamectl set-hostname livecd-dga` dans livesys APRÈS le `echo` dans `/etc/hostname`.

### Icône "sens interdit" sans barre horizontale

**Symptôme** : Le panneau "sens interdit" (cercle rouge) n'a pas la barre au milieu.

**Cause** : L'icône `process-stop` est incomplète sans `adwaita-icon-theme`.

**Fix** : Ajouter `adwaita-icon-theme` dans `%packages`. (Appliqué en v30 — à retester car toujours reporté manquant.)

### Disque plein (ENOSPC)

**Symptôme** : Toutes les commandes échouent avec `ENOSPC`.

**Cause** : Accumulation des ISOs builds (1.7 GB chacun) dans `/tmp`.

**Fix** : `rm -f AlmaLinux-8-Live-Custom-v2[0-9].iso`

### Port 8080 inaccessible malgré iptables ouvert

**Symptôme** : `curl: (7) Failed to connect to ... port 8080: No route to host`, même avec firewall désactivé.

**Cause** : Filtrage au niveau hyperviseur/ESXi sur le réseau 192.168.88.0/24.

**Workaround** : Tunnel SSH ou transfert via `cat` binaire sur SSH (SSH_ASKPASS + setsid, sans PTY).

---

## Historique des versions

| Version | Date | Changements |
|---------|------|-------------|
| v30 | 2026-05-21 | Fix dialout (liveuser dans groupe dialout), fix hostname (hostnamectl), adwaita-icon-theme |
| v29 | 2026-05-20 | Fix DiskIndicator (/proc/diskstats), auto-toram, boot mode popup |
| v28 | 2026-05-19 | Ménage sessions GNOME/Xfce, suppression gnome-tour, pawucontrol, pipewire |
| v27 | 2026-05-18 | Migration Xfce→GNOME, extension systemMonitor, check disque dur |
| v26 | 2026-05-17 | MemIndicator fix (MemAvailable depuis /proc/meminfo) |
| v25 | 2026-05-16 | Extension GNOME systemMonitor avec auto-détection interface réseau |
| v1-v24 | — | Versions antérieures (détails dans les kickstarts archivés) |
