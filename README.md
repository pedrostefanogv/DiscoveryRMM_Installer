# DiscoveryRMM_Installer

Standalone Linux installer and operations toolkit for [Discovery RMM](https://github.com/pedrostefanogv/DiscoveryRMM_API).

---

## Português (PT-BR)

### Início rápido (interativo)

Requer **Ubuntu** ou **Debian** com acesso `root` ou `sudo`.

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/pedrostefanogv/DiscoveryRMM_Installer/main/install.sh)"
```

### Escolher canal / branch da aplicação

A versão do **instalador** (`DISCOVERY_INSTALLER_REF` / `--installer-ref`) é independente da **branch da aplicação** (`--branch` / `DISCOVERY_RELEASE_CHANNEL` / `DISCOVERY_GIT_BRANCH`).

```bash
# Canal estável (release)
bash -c "$(curl -fsSL https://raw.githubusercontent.com/pedrostefanogv/DiscoveryRMM_Installer/main/install.sh)" -- --branch release

# Canal beta
bash -c "$(curl -fsSL https://raw.githubusercontent.com/pedrostefanogv/DiscoveryRMM_Installer/main/install.sh)" -- --branch beta

# Canal dev
bash -c "$(curl -fsSL https://raw.githubusercontent.com/pedrostefanogv/DiscoveryRMM_Installer/main/install.sh)" -- --branch dev

# Canal lts
bash -c "$(curl -fsSL https://raw.githubusercontent.com/pedrostefanogv/DiscoveryRMM_Installer/main/install.sh)" -- --branch lts
```

### Atualizar instalação existente

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/pedrostefanogv/DiscoveryRMM_Installer/main/install.sh)" -- --mode update
```

Outros modos disponíveis via `--mode`: `full`, `update`, `nats`, `maintenance`.

### Fixar versão do instalador (tag / ref)

```bash
# Via variável de ambiente
DISCOVERY_INSTALLER_REF=v1.0.0 bash -c "$(curl -fsSL https://raw.githubusercontent.com/pedrostefanogv/DiscoveryRMM_Installer/v1.0.0/install.sh)"

# Ou via flag --installer-ref
bash -c "$(curl -fsSL https://raw.githubusercontent.com/pedrostefanogv/DiscoveryRMM_Installer/main/install.sh)" -- --installer-ref v1.0.0 --branch release
```

### Execução não interativa com arquivo de configuração

```bash
cp linux/discovery-install.env.example discovery-install.env
chmod 600 discovery-install.env
./linux/install_discovery_server.sh --config ./discovery-install.env --non-interactive
```

---

## English (EN)

### Quickstart (interactive)

Requires **Ubuntu** or **Debian** with `root` or `sudo` access.

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/pedrostefanogv/DiscoveryRMM_Installer/main/install.sh)"
```

### Select application channel / branch

The **installer ref** (`DISCOVERY_INSTALLER_REF` / `--installer-ref`) is decoupled from the **application branch** (`--branch` / `DISCOVERY_RELEASE_CHANNEL` / `DISCOVERY_GIT_BRANCH`).

```bash
# Stable channel (release)
bash -c "$(curl -fsSL https://raw.githubusercontent.com/pedrostefanogv/DiscoveryRMM_Installer/main/install.sh)" -- --branch release

# Beta channel
bash -c "$(curl -fsSL https://raw.githubusercontent.com/pedrostefanogv/DiscoveryRMM_Installer/main/install.sh)" -- --branch beta

# Dev channel
bash -c "$(curl -fsSL https://raw.githubusercontent.com/pedrostefanogv/DiscoveryRMM_Installer/main/install.sh)" -- --branch dev

# LTS channel
bash -c "$(curl -fsSL https://raw.githubusercontent.com/pedrostefanogv/DiscoveryRMM_Installer/main/install.sh)" -- --branch lts
```

### Update an existing installation

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/pedrostefanogv/DiscoveryRMM_Installer/main/install.sh)" -- --mode update
```

Available modes via `--mode`: `full`, `update`, `nats`, `maintenance`.

### Pin the installer version (tag / ref)

```bash
# Using environment variable
DISCOVERY_INSTALLER_REF=v1.0.0 bash -c "$(curl -fsSL https://raw.githubusercontent.com/pedrostefanogv/DiscoveryRMM_Installer/v1.0.0/install.sh)"

# Or using --installer-ref flag
bash -c "$(curl -fsSL https://raw.githubusercontent.com/pedrostefanogv/DiscoveryRMM_Installer/main/install.sh)" -- --installer-ref v1.0.0 --branch release
```

### Non-interactive execution with a config file

```bash
cp linux/discovery-install.env.example discovery-install.env
chmod 600 discovery-install.env
./linux/install_discovery_server.sh --config ./discovery-install.env --non-interactive
```

---

## Testing

```bash
bash linux/tests/test_cloudflared_install.sh
bash linux/tests/test_installer_improvements.sh
```

## License

[MIT](LICENSE)
