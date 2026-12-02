# Assignment 2 - Configuration Management Automation with Ansible and Packer

The write-up is in [REPORT.md](REPORT.md). Evidence is in [evidence/](evidence/).

| Path | What |
|---|---|
| `terraform/` | Tagged targets (`Lab=assignment2`, `Role=web`), SSM only, no port 22 |
| `ansible/inventory/` | `amazon.aws.aws_ec2` dynamic inventory |
| `ansible/roles/webserver/` | The role (`ansible-galaxy init` layout) |
| `packer/` | Golden AMI built from the same role |
| `scripts/boot-to-ready.sh` | Boot-to-ready timer used for both measurements |
| `../.github/workflows/assignment2-deploy.yml` | Apply, then converge |
