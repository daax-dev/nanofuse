# nanofuse Vagrant Dev Environment

Disposable VM with full sudo + nested KVM for end-to-end nanofuse development and testing. Designed for AI agents (Claude) and humans alike.

## What You Get

One `vagrant up` gives you a fully provisioned Ubuntu 24.04 VM when the selected provider exposes Linux KVM to the guest. Firecracker requires `/dev/kvm`; macOS/Windows providers that cannot expose KVM are useful for capability preflight only and will fail before any Firecracker VM boot.

On this Apple M2 Max host, Apple Virtualization reports nested virtualization unsupported. Parallels Desktop 26.1.1 accepts `--nested-virt on`, but the VM does not start with that setting. This machine cannot be used as the Firecracker runtime host through Parallels.

With KVM available, the guest includes:

- **Go 1.26.12** + mage build system
- **Firecracker 1.16.1** + jailer
- **Docker** (for base image builds)
- **nanofuse** built from source (CLI + daemon + register-local-image)
- **Base microVM image** (kernel + rootfs) built and registered on x86_64 guests
- **nanofused** configured as systemd service
- **Network tools** (iptables, dnsmasq, iproute2) for security layer testing
- **Full sudo** — install packages, modify iptables, run Firecracker, anything

## Quick Start

```bash
# From this directory
vagrant up                         # ~10-15 min first run (kernel build)
vagrant ssh                        # full sudo inside
vagrant ssh -c "sudo systemctl start nanofused"
curl http://127.0.0.1:18080/health # host -> guest API forwarded port
vagrant destroy -f                 # clean slate
```

Set `NANOFUSE_API_HOST_PORT=<port>` before `vagrant up` to change the host forwarded port. The guest daemon listens on `0.0.0.0:8080` inside the VM.

## Box Source

The default box, `bento/ubuntu-24.04`, is downloaded from HashiCorp's public registry, which is [scheduled to be decommissioned on December 31, 2026](https://www.hashicorp.com/en/blog/hcp-vagrant-deprecation-important-dates-and-migration-guidance). After that, expect `vagrant up` to fail on machines that do not already have the box. These variables select another source:

| Variable | Default | Meaning |
|----------|---------|---------|
| `VM_BOX` | `bento/ubuntu-24.04` | Base box name |
| `VM_BOX_URL` | unset | Where to get the box: a `metadata.json` or `.box` file, as a `file://` or `https://` URL |
| `VM_BOX_VERSION` | `202508.03.0` for libvirt, otherwise unset (latest) | Box version; leave unset when `VM_BOX_URL` is a `.box` file |

`202508.03.0` is the newest version of the default box with a libvirt build. That default does not apply when you set `VM_BOX_URL` or another `VM_BOX`.

**Save a copy** on a machine that has the box (`vagrant box list` shows the provider and version):

```bash
vagrant box repackage bento/ubuntu-24.04 libvirt 202508.03.0   # writes ./package.box
sha256sum package.box
```

**Use a saved `.box` file:**

```bash
VM_BOX=local/ubuntu-24.04 VM_BOX_URL=file:///path/to/package.box vagrant up
```

**Use a `metadata.json`** to have Vagrant check the version and checksum. `name` must equal `VM_BOX`:

```json
{
  "name": "local/ubuntu-24.04",
  "versions": [
    {
      "version": "202508.03.0",
      "providers": [
        {
          "name": "libvirt",
          "architecture": "amd64",
          "default_architecture": true,
          "url": "file:///path/to/package.box",
          "checksum_type": "sha256",
          "checksum": "<sha256 of package.box>"
        }
      ]
    }
  ]
}
```

```bash
VM_BOX=local/ubuntu-24.04 VM_BOX_VERSION=202508.03.0 \
  VM_BOX_URL=file:///path/to/metadata.json vagrant up
```

Vagrant only reads `VM_BOX_URL` when no installed box matches `VM_BOX`, so give a saved box its own name. Only use boxes from a source you trust.

## Placement

This is designed to work from two locations:

### Inside nanofuse repo (recommended)
```
nanofuse/
  dev/
    vagrant/
      Vagrantfile    # auto-detects ../../go.mod
      setup.sh
      verify.sh
      test/
      README.md
      docs/
```

### Standalone (with env var)
```bash
NANOFUSE_SRC=~/ps/daax/nanofuse vagrant up
```

## Agent Workflow

From the host, automation runs commands inside the VM:

```bash
# Build and test
vagrant ssh -c "cd /nanofuse && sudo mage all"
vagrant ssh -c "cd /nanofuse && sudo mage testAll"

# Start daemon and create VMs
vagrant ssh -c "sudo systemctl start nanofused"
vagrant ssh -c "nanofuse health"
vagrant ssh -c "nanofuse vm list"

# Test security layers
vagrant ssh -c "sudo iptables -L -n"
vagrant ssh -c "sudo /nanofuse/scripts/e2e-test.sh"

# Re-provision after source changes (re-syncs /nanofuse)
vagrant provision

# Closed-loop validation from host
./closed-loop.sh

# Nuclear option
vagrant destroy -f && vagrant up
```

## What's Inside the VM

| Path | Contents |
|------|----------|
| `/nanofuse` | Source code (rsynced from host) |
| `/usr/local/bin/nanofuse` | CLI binary |
| `/usr/local/bin/nanofused` | Daemon binary |
| `/usr/local/bin/firecracker` | Firecracker binary |
| `/etc/nanofuse/nanofused.yaml` | Daemon config |
| `/var/lib/nanofuse/` | Data directory (DB, images) |
| `/var/lib/nanofuse/images/` | vmlinux + rootfs.ext4 |
| `/vagrant-scripts/` | These setup/verify scripts |
| `127.0.0.1:18080` on host | Forwarded to guest `nanofused` TCP API port 8080 |

## VM Specs

- Ubuntu 24.04 (`bento/ubuntu-24.04` by default; see [Box Source](#box-source))
- 4 vCPUs, 4GB RAM
- KVM host-passthrough for libvirt (nested virtualization)
- vagrant-libvirt provider on Linux hosts
- vagrant-parallels provider preflight on macOS; Firecracker validation still requires `/dev/kvm` inside the guest
- Optional Parallels nested virtualization request with `NANOFUSE_PARALLELS_NESTED=1`; unsupported hosts may fail before guest boot

## Security Layer Testing

This VM is the testbed for porting microvm-sandbox's proven security layers into nanofuse:

1. **Escape containment** — 13 attack vectors (port from `microvm-sandbox/escape/`)
2. **Filesystem isolation** — sentinel file tests
3. **L3/L4 firewall** — per-TAP iptables rules (nanofuse advantage over Kata)
4. **DNS filtering** — dnsmasq domain allow/block
5. **SPIFFE identity + Vault** — JWT-SVID issuance and secret retrieval

See `docs/` for the full reuse analysis.

## Troubleshooting

```bash
# VM won't boot
vagrant up --debug 2>&1 | tail -50

# nanofused won't start
vagrant ssh -c "sudo journalctl -u nanofused -n 50"

# Rebuild nanofuse after source changes
vagrant ssh -c "cd /nanofuse && sudo mage all && sudo cp bin/* /usr/local/bin/"

# Re-sync source without full reprovision
vagrant rsync

# KVM not available inside VM
# Ensure the provider exposes Linux KVM to the guest. libvirt uses
# lv.cpu_mode = "host-passthrough" and lv.nested = true.
# On macOS arm64, check Apple nested virtualization support:
# swift -e 'import Virtualization; print(VZGenericPlatformConfiguration.isNestedVirtualizationSupported)'
# On Parallels, NANOFUSE_PARALLELS_NESTED=1 requests nested virtualization.
# If Apple reports false or the VM cannot start with that flag, the
# host/provider cannot run the Firecracker closed loop locally.
```
