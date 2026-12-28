# Changelog

All notable changes to this project will be documented in this file.

## [1.0.0] - 2026-12-28

### Added
- Extracted the standalone Linux server installer from `DiscoveryRMM_API` into `pedrostefanogv/DiscoveryRMM_Installer`.
- Added root `install.sh` wrapper supporting local execution and remote bootstrap from `raw.githubusercontent.com`.
- Decoupled installer ref (`DISCOVERY_INSTALLER_REF` / `--installer-ref`, default `main`) from application branch (`--branch` / `DISCOVERY_RELEASE_CHANNEL` / `DISCOVERY_GIT_BRANCH`, default `release`).
- Added CI workflow (`.github/workflows/ci.yml`) running ShellCheck, offline bash tests, and Gitleaks secret scanning.
- Added bilingual (PT-BR / EN) `README.md`, `LICENSE` (MIT), `.gitignore`, `.shellcheckrc`, and `.github/CODEOWNERS`.
