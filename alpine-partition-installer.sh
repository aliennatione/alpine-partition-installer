#!/bin/sh
set -eu

VERSION="1.0.0"
SCRIPT_NAME=$(basename "$0")

TARGET_PART=""
MOUNT_POINT="/mnt"
FS_TYPE="ext4"
HOSTNAME_ALPINE="alpine"
FORMAT_PARTITION="no"
EFI_PART=""
EFI_MOUNT_MODE="none"
KERNEL_FLAVOR="lts"
NETWORK_SERVICE="networking"
SKIP_SETUP_ALPINE="no"
NO_CHROOT="no"
GENERATE_GRUB_SNIPPET="yes"

usage() {
cat <<USAGE
$SCRIPT_NAME v$VERSION

Installa Alpine Linux in una partizione specifica senza installare un bootloader,
lasciando a GRUB del sistema principale la gestione dell'avvio.

Uso:
  $SCRIPT_NAME --target /dev/sdXY [opzioni]

Opzioni principali:
  --target DEV           Partizione root di Alpine, es. /dev/sda3 (obbligatorio)
  --mount-point PATH     Mount point temporaneo, default: /mnt
  --fs-type TYPE         Filesystem atteso/da creare, default: ext4
  --hostname NAME        Hostname del nuovo sistema, default: alpine
  --format               Formatta la partizione target
  --efi-part DEV         Partizione EFI da montare nel nuovo sistema
  --efi-mount MODE       boot | boot-efi | none, default: none
  --kernel-flavor NAME   lts | virt | vanilla, default: lts
  --network-service SVC  Servizio OpenRC da abilitare, default: networking
  --skip-setup-alpine    Non lancia setup-alpine
  --no-chroot            Non esegue rc-update nel sistema installato
  --no-grub-snippet      Non genera il file GRUB 40_custom di esempio
  --help                 Mostra questo aiuto

Esempi:
  $SCRIPT_NAME --target /dev/sda3 --format --hostname alpine-lab
  $SCRIPT_NAME --target /dev/nvme0n1p5 --fs-type ext4 --efi-part /dev/nvme0n1p1 --efi-mount boot-efi
USAGE
}

log() {
    printf '%s\n' "$*"
}

warn() {
    printf 'WARN: %s\n' "$*" >&2
}

fail() {
    printf 'ERRORE: %s\n' "$*" >&2
    exit 1
}

require_cmd() {
    command -v "$1" >/dev/null 2>&1 || fail "comando richiesto non trovato: $1"
}

confirm() {
    prompt="$1"
    printf '%s [scrivi YES]: ' "$prompt"
    read -r answer
    [ "$answer" = "YES" ] || fail "operazione annullata"
}

cleanup() {
    if [ -n "${EFI_MOUNTED_AT:-}" ] && findmnt -rn "$EFI_MOUNTED_AT" >/dev/null 2>&1; then
        umount "$EFI_MOUNTED_AT" >/dev/null 2>&1 || true
    fi
    for p in dev proc sys; do
        if findmnt -rn "$MOUNT_POINT/$p" >/dev/null 2>&1; then
            umount "$MOUNT_POINT/$p" >/dev/null 2>&1 || true
        fi
    done
    if findmnt -rn "$MOUNT_POINT" >/dev/null 2>&1; then
        umount "$MOUNT_POINT" >/dev/null 2>&1 || true
    fi
}

parse_args() {
    while [ $# -gt 0 ]; do
        case "$1" in
            --target) TARGET_PART="$2"; shift 2 ;;
            --mount-point) MOUNT_POINT="$2"; shift 2 ;;
            --fs-type) FS_TYPE="$2"; shift 2 ;;
            --hostname) HOSTNAME_ALPINE="$2"; shift 2 ;;
            --format) FORMAT_PARTITION="yes"; shift ;;
            --efi-part) EFI_PART="$2"; shift 2 ;;
            --efi-mount) EFI_MOUNT_MODE="$2"; shift 2 ;;
            --kernel-flavor) KERNEL_FLAVOR="$2"; shift 2 ;;
            --network-service) NETWORK_SERVICE="$2"; shift 2 ;;
            --skip-setup-alpine) SKIP_SETUP_ALPINE="yes"; shift ;;
            --no-chroot) NO_CHROOT="yes"; shift ;;
            --no-grub-snippet) GENERATE_GRUB_SNIPPET="no"; shift ;;
            --help|-h) usage; exit 0 ;;
            *) fail "opzione non riconosciuta: $1" ;;
        esac
    done
}

validate_args() {
    [ "$(id -u)" -eq 0 ] || fail "eseguire come root"
    [ -n "$TARGET_PART" ] || fail "specificare --target /dev/XYZ"
    [ -b "$TARGET_PART" ] || fail "device target non valido: $TARGET_PART"
    [ "$TARGET_PART" != "$EFI_PART" ] || fail "target ed EFI non possono coincidere"

    case "$FS_TYPE" in
        ext4|ext3|ext2|xfs|btrfs) ;;
        *) fail "filesystem non supportato da questo script: $FS_TYPE" ;;
    esac

    case "$EFI_MOUNT_MODE" in
        none|boot|boot-efi) ;;
        *) fail "--efi-mount deve essere one of: none, boot, boot-efi" ;;
    esac

    case "$KERNEL_FLAVOR" in
        lts|virt|vanilla) ;;
        *) fail "--kernel-flavor deve essere: lts, virt oppure vanilla" ;;
    esac

    if [ -n "$EFI_PART" ]; then
        [ -b "$EFI_PART" ] || fail "device EFI non valido: $EFI_PART"
        [ "$EFI_MOUNT_MODE" != "none" ] || warn "EFI specificata ma --efi-mount=none: la partizione EFI non verrà montata"
    fi

    if findmnt -rn -S "$TARGET_PART" >/dev/null 2>&1; then
        fail "la partizione target risulta già montata"
    fi
}

prepare_mounts() {
    mkdir -p "$MOUNT_POINT"
    mount "$TARGET_PART" "$MOUNT_POINT"

    if [ -n "$EFI_PART" ] && [ "$EFI_MOUNT_MODE" != "none" ]; then
        case "$EFI_MOUNT_MODE" in
            boot)
                EFI_MOUNTED_AT="$MOUNT_POINT/boot"
                ;;
            boot-efi)
                EFI_MOUNTED_AT="$MOUNT_POINT/boot/efi"
                ;;
        esac
        mkdir -p "$EFI_MOUNTED_AT"
        mount "$EFI_PART" "$EFI_MOUNTED_AT"
    fi
}

format_target() {
    [ "$FORMAT_PARTITION" = "yes" ] || return 0
    confirm "Confermi la formattazione di $TARGET_PART con filesystem $FS_TYPE"
    case "$FS_TYPE" in
        ext4) mkfs.ext4 -F "$TARGET_PART" ;;
        ext3) mkfs.ext3 -F "$TARGET_PART" ;;
        ext2) mkfs.ext2 -F "$TARGET_PART" ;;
        xfs) mkfs.xfs -f "$TARGET_PART" ;;
        btrfs) mkfs.btrfs -f "$TARGET_PART" ;;
    esac
}

run_setup_alpine() {
    [ "$SKIP_SETUP_ALPINE" = "yes" ] && return 0
    log "[1/7] Avvio setup-alpine"
    log "Completa tastiera, rete, mirror, timezone e password."
    log "Non usare il setup guidato del disco per installare su altri dischi/partizioni."
    setup-alpine
}

install_system() {
    log "[2/7] Installazione Alpine in sys mode senza bootloader"
    BOOTLOADER=none setup-disk -m sys "$MOUNT_POINT"
}

configure_identity() {
    log "[3/7] Configurazione hostname"
    printf '%s\n' "$HOSTNAME_ALPINE" > "$MOUNT_POINT/etc/hostname"
}

configure_fstab() {
    log "[4/7] Verifica e correzione di fstab"
    TARGET_UUID=$(blkid -s UUID -o value "$TARGET_PART")
    TARGET_FSTYPE=$(blkid -s TYPE -o value "$TARGET_PART")
    ROOT_LINE="UUID=$TARGET_UUID  /  $TARGET_FSTYPE  rw,relatime  0  1"

    [ -d "$MOUNT_POINT/etc" ] || fail "installazione incompleta: $MOUNT_POINT/etc non trovato"

    if [ -f "$MOUNT_POINT/etc/fstab" ]; then
        cp "$MOUNT_POINT/etc/fstab" "$MOUNT_POINT/etc/fstab.bak"
        awk -v newline="$ROOT_LINE" '
            $2 == "/" { print newline; done=1; next }
            { print }
            END { if (!done) print newline }
        ' "$MOUNT_POINT/etc/fstab" > "$MOUNT_POINT/etc/fstab.new"
        mv "$MOUNT_POINT/etc/fstab.new" "$MOUNT_POINT/etc/fstab"
    else
        printf '%s\n' "$ROOT_LINE" > "$MOUNT_POINT/etc/fstab"
    fi

    if [ -n "$EFI_PART" ] && [ "$EFI_MOUNT_MODE" != "none" ]; then
        EFI_UUID=$(blkid -s UUID -o value "$EFI_PART")
        case "$EFI_MOUNT_MODE" in
            boot)
                EFI_LINE="UUID=$EFI_UUID  /boot      vfat  umask=0077  0  2"
                ;;
            boot-efi)
                EFI_LINE="UUID=$EFI_UUID  /boot/efi  vfat  umask=0077  0  2"
                ;;
        esac
        grep -q "UUID=$EFI_UUID" "$MOUNT_POINT/etc/fstab" 2>/dev/null || printf '%s\n' "$EFI_LINE" >> "$MOUNT_POINT/etc/fstab"
    fi
}

configure_services() {
    [ "$NO_CHROOT" = "yes" ] && return 0
    log "[5/7] Abilitazione servizi essenziali nel sistema installato"
    mount --bind /dev "$MOUNT_POINT/dev"
    mount --bind /proc "$MOUNT_POINT/proc"
    mount --bind /sys "$MOUNT_POINT/sys"
    chroot "$MOUNT_POINT" /bin/sh -eu -c "rc-update add '$NETWORK_SERVICE' default || true"
}

detect_kernel_paths() {
    log "[6/7] Rilevamento kernel e initramfs"
    KERNEL_FILE="/boot/vmlinuz-$KERNEL_FLAVOR"
    INITRAMFS_FILE="/boot/initramfs-$KERNEL_FLAVOR"

    [ -f "$MOUNT_POINT$KERNEL_FILE" ] || warn "kernel non trovato in $MOUNT_POINT$KERNEL_FILE"
    [ -f "$MOUNT_POINT$INITRAMFS_FILE" ] || warn "initramfs non trovato in $MOUNT_POINT$INITRAMFS_FILE"
}

generate_grub_snippet() {
    [ "$GENERATE_GRUB_SNIPPET" = "yes" ] || return 0
    log "[7/7] Generazione snippet GRUB di esempio"
    mkdir -p "$MOUNT_POINT/root"
    cat > "$MOUNT_POINT/root/grub-40_custom.alpine.example" <<EOF2
menuentry "Alpine Linux ($KERNEL_FLAVOR)" --class alpine --class gnu-linux {
    insmod part_gpt
    insmod part_msdos
    insmod ext2

    search --no-floppy --fs-uuid --set=root $TARGET_UUID
    linux $KERNEL_FILE root=UUID=$TARGET_UUID rootfstype=$TARGET_FSTYPE modules=sd-mod,usb-storage,$TARGET_FSTYPE quiet
    initrd $INITRAMFS_FILE
}
EOF2
}

print_summary() {
    log ""
    log "Installazione completata."
    log ""
    log "Root Alpine:      $TARGET_PART"
    log "UUID root:        $TARGET_UUID"
    log "Filesystem root:  $TARGET_FSTYPE"
    log "Hostname:         $HOSTNAME_ALPINE"
    if [ -n "$EFI_PART" ] && [ "$EFI_MOUNT_MODE" != "none" ]; then
        log "EFI:              $EFI_PART montata su $EFI_MOUNTED_AT"
    else
        log "EFI:              non gestita da questo script"
    fi
    log "Kernel atteso:    $KERNEL_FILE"
    log "Initramfs atteso: $INITRAMFS_FILE"
    log ""
    log "File utili nel sistema installato:"
    log "- $MOUNT_POINT/etc/fstab"
    if [ "$GENERATE_GRUB_SNIPPET" = "yes" ]; then
        log "- $MOUNT_POINT/root/grub-40_custom.alpine.example"
    fi
    log ""
    log "Passi successivi sul sistema principale:"
    log "1. Monta la partizione Alpine e verifica kernel/initramfs dentro /boot."
    log "2. Copia lo snippet GRUB da grub-40_custom.alpine.example in /etc/grub.d/40_custom."
    log "3. Rigenera grub.cfg con update-grub oppure grub-mkconfig -o /boot/grub/grub.cfg."
}

main() {
    require_cmd setup-alpine
    require_cmd setup-disk
    require_cmd blkid
    require_cmd lsblk
    require_cmd mount
    require_cmd umount
    require_cmd chroot
    require_cmd findmnt
    parse_args "$@"
    validate_args

    log "=== Alpine Linux partition installer ==="
    log "Target       : $TARGET_PART"
    log "Mount point  : $MOUNT_POINT"
    log "FS type      : $FS_TYPE"
    log "Hostname     : $HOSTNAME_ALPINE"
    log "Format       : $FORMAT_PARTITION"
    log "EFI part     : ${EFI_PART:-nessuna}"
    log "EFI mount    : $EFI_MOUNT_MODE"
    log "Kernel       : $KERNEL_FLAVOR"
    log ""
    lsblk -f "$TARGET_PART" || true
    [ -n "$EFI_PART" ] && lsblk -f "$EFI_PART" || true
    log ""

    confirm "Verifica con attenzione i device sopra. Procedere con l'installazione su $TARGET_PART"
    trap cleanup EXIT INT TERM

    format_target
    prepare_mounts
    run_setup_alpine
    install_system
    configure_identity
    configure_fstab
    configure_services
    detect_kernel_paths
    generate_grub_snippet
    print_summary
}

main "$@"
