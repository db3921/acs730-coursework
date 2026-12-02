# webserver

Configures an Amazon Linux 2023 host as a small web server: installs the
packages, creates an unprivileged service account, renders the landing page
and a systemd unit from templates, and keeps the service enabled and running.

## Role variables (defaults/main.yml)

| Variable | Default | Used in |
|---|---|---|
| `app_user` | `acs730web` | service account, file ownership, unit file |
| `app_dir` | `/opt/acs730-web` | document root |
| `app_port` | `80` | unit file, landing page |
| `site_title` | `ACS730 Assignment 2` | landing page, unit description |
| `build_tag` | `ansible-converge` | landing page (Packer sets `golden-ami`) |
| `app_packages` | `python3`, `rsync` | dnf task |

## Idempotency

Every task is a module that compares the host's real state with the desired
state, packages use `state: present`, and the only restart is a handler that
fires when the unit file changes. A second run reports `changed=0`.

## Example

```yaml
- hosts: role_web
  become: true
  roles:
    - webserver
```
