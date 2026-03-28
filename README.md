# Alpine partition installer

Tool Bash per installare Alpine Linux in una partizione dedicata senza installare un nuovo bootloader, lasciando a GRUB del sistema principale la gestione del boot.

## Cosa include

Lo script dispone di validazione dei device, conferma interattiva forte prima di procedere, formattazione solo esplicita con `--format`, gestione opzionale della partizione EFI, aggiornamento conservativo di `fstab`, bind mount per `chroot` e generazione automatica di una voce GRUB di esempio nel sistema installato  [wiki.alpinelinux](https://wiki.alpinelinux.org/wiki/Setting_up_disks_manually).  
Il template `40_custom` è separato, così da poterlo riusare o adattare senza dover scavare dentro lo script  [wiki.alpinelinux](https://wiki.alpinelinux.org/wiki/Dualbooting).

## Utilizzo

### Esempio classico BIOS o installazione semplice su partizione dedicata

```sh
chmod +x alpine-partition-installer.sh
sudo ./alpine-partition-installer.sh --target /dev/sda3 --format --hostname alpine-lab
```

### Esempio UEFI con ESP già esistente

```sh
sudo ./alpine-partition-installer.sh \
  --target /dev/nvme0n1p5 \
  --format \
  --hostname alpine-uefi \
  --efi-part /dev/nvme0n1p1 \
  --efi-mount boot-efi
```

Dopo l’installazione, monta la partizione Alpine dal sistema principale, controlla che in `/boot` ci siano davvero `vmlinuz-*` e `initramfs-*`, poi copia o adatta lo snippet GRUB generato e rigenera `grub.cfg`  [wiki.alpinelinux](https://wiki.alpinelinux.org/wiki/Dualbooting).

### Dopo l'installazione

1. Avvia il sistema principale.
2. Verifica i file in `/boot` della partizione Alpine.
3. Copia lo snippet generato in `/etc/grub.d/40_custom`.
4. Rigenera la configurazione di GRUB.

## Note tecniche

Il tool presume un uso consapevole di `setup-alpine`: va bene per tastiera, rete, mirror, password e timezone, ma non va usato per rifare il setup automatico completo del disco se si vuole mantenere il controllo della macchina.
Resta importante verificare a mano il nome del kernel installato, perché `lts`, `virt` e `vanilla` cambiano i percorsi usati nella voce GRUB e Alpine non garantisce che ogni installazione abbia sempre gli stessi file di boot.

## Bibliografia

- [Alpine Linux Wiki, System Disk Mode](https://wiki.alpinelinux.org/wiki/System_Disk_Mode)
- [Alpine Linux Wiki, Setting up disks manually](https://wiki.alpinelinux.org/wiki/Setting_up_disks_manually)
- [Alpine Linux Wiki, Dualbooting](https://wiki.alpinelinux.org/wiki/Dualbooting)
- [Alpine Linux Wiki, Bootloaders](https://wiki.alpinelinux.org/wiki/Bootloaders)
- [Alpine Linux Wiki, Installation](https://wiki.alpinelinux.org/wiki/Installation)
- [Script ufficiale `setup-disk`](https://github.com/alpinelinux/alpine-conf/blob/master/setup-disk.in)
- [Troglobit, Boot Alpine Linux with GRUB](https://troglobit.com/2017/09/09/boot-alpine-linux-with-grub/)
