# Auto-install templates

Templates are inert until referenced by the `auto_install` array in `/ventoy/ventoy.json`. Replace placeholder SSH keys (`AAAA...`) and disk targets before use.

| Template | Distro family | Boot parameter injected by Ventoy |
| --- | --- | --- |
| `ubuntu-preseed.cfg` | Ubuntu / Debian | `auto=true priority=critical preseed/file=/ventoy/script/ubuntu-preseed.cfg` |
| `kickstart.cfg` | Fedora / RHEL / Rocky / Alma | `inst.ks=hd:LABEL=ventoy:/ventoy/script/kickstart.cfg` |
| `windows-unattended.xml` | Windows 10/11 | autounattend.xml injection |
| `cloud-init-user-data.yaml` | Cloud images / Ubuntu Server cloud | cloud-init NoCloud seed |
| `cloud-init-meta-data.yaml` | companion to user-data | cloud-init NoCloud seed |

Example `ventoy.json` entry (merge with `ventoy-suite`-style identity-aware merge):

```json
{
  "auto_install": [
    {
      "image": "/ISO/ubuntu-24.04.1-live-server-amd64.iso",
      "template": "/ventoy/script/ubuntu-preseed.cfg"
    },
    {
      "image": "/ISO/Fedora-Workstation-Live-x86_64.iso",
      "template": "/ventoy/script/kickstart.cfg"
    }
  ]
}
```

For cloud-init injection, use the `injection` plugin instead:

```json
{
  "injection": [
    {
      "image": "/ISO/ubuntu-24.04-live-server-amd64.iso",
      "injection": {
        "archive": "/ventoy/script/cloud-init-seed.tar.gz",
        "target": "/"
      }
    }
  ]
}
```
