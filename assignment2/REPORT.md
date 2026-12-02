# Assignment 2 - Configuration Management Automation with Ansible and Packer

## 1. Introduction

This assignment reaches one end state two ways: an Amazon Linux 2023 web server
running a systemd-managed Python HTTP service, with a landing page rendered from
an Ansible template. The first way configures the server after it boots: Terraform
creates tagged instances, a dynamic inventory finds them by tag, and the GitHub
Actions pipeline runs an Ansible role over Session Manager straight after
`terraform apply`. The second way bakes the same role into a golden AMI with Packer
ahead of time, so an instance launched from it needs no configuration at all.
Both paths use the same role, so the only difference between them is *when* the
configuration work happens, and the boot-to-ready measurements in section 7 show
what that costs.

## 2. Dynamic inventory (Task 1)

- File: `ansible/inventory/assignment2.aws_ec2.yml`, plugin `amazon.aws.aws_ec2`,
  enabled explicitly in `ansible/ansible.cfg` (`[inventory] enable_plugins`).
- Tag contract with Terraform: `Lab=assignment2` selects the hosts, `Role=web`
  becomes the group `role_web` through `keyed_groups`. Only `running` instances
  are returned, so terminated ones never linger in the host list.
- No host list, IP or instance id is written anywhere in the code; hosts are
  addressed by instance id at run time because that is what Session Manager
  connects to.
- Evidence: `evidence/inventory-graph.txt` shows `@role_web` with the two
  Terraform instances.

The inventory proved it is dynamic during the timing run: adding a third instance
with `terraform apply -var instance_count=3` put it into `role_web` on the very
next query, and Ansible reached it by its new instance id without a single file
being edited.

## 3. The role (Task 2)

- Created with `ansible-galaxy init`; the full layout (defaults, files, handlers,
  meta, tasks, templates, tests, vars, README.md) is in `evidence/role-tree.txt`.
- `defaults/main.yml` holds every value the templates render (`app_user`,
  `app_dir`, `app_port`, `site_title`, `build_tag`, `app_packages`).
- `templates/index.html.j2` renders the title, service account, port and build
  tag from those defaults plus host facts; `templates/acs730-web.service.j2`
  renders the systemd unit. `evidence/template-rendered.txt` shows both read
  back off the hosts.
- The unit-file task notifies the `Restart acs730-web` handler, which is the only
  restart in the role.
- `site.yml` is a thin play that applies the role; it targets `hosts: all` so the
  same play works for Packer's build host, and the pipeline limits it with
  `-l role_web`.

Why each task is idempotent: every task is a module that compares the host's real
state with the desired state before acting, and there is no `shell` or `command`
task anywhere. `dnf` uses `state: present`, not `latest`, so an upstream release
cannot make a run report `changed`. `user` and `file` only act when the account or
directory differs in owner, group or mode. `template` compares a checksum of the
rendered output with the file on disk. `systemd` with `state: started` and
`enabled: true` does nothing when the service is already running and enabled, and
the restart lives in a handler, so it only fires when the unit file actually changed.

## 4. Idempotency proof (Task 3)

Two consecutive runs against the same two hosts, nothing edited in between:

- `evidence/idempotency-run1.txt`: `ok=8 changed=6 failed=0` on both hosts (the
  service account, directory, two templates and service were created, and the
  handler restarted the service once).
- `evidence/idempotency-run2.txt`:

```
i-...  : ok=7    changed=0    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
i-...  : ok=7    changed=0    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
```

`changed=0` on the second run does not mean the playbook did nothing: every task
checked the real state of the host and found it already matched what the role
asks for, and the handler did not fire because nothing notified it. That is what
makes the same command safe to run on a fresh instance and on a configured one,
and safe to run from a pipeline on every merge. The pipeline run in section 5
confirmed it a third time: `changed=0 failed=0` on both hosts.

## 5. Pipeline integration (Task 4)

Workflow: `.github/workflows/assignment2-deploy.yml`, at the repository root and
scoped to `assignment2/**`. On a push to `main` the `apply and converge` job runs
terraform init, plan and apply, then **"Converge the instances with Ansible" as the
very next step**, with nothing manual in between. Pull requests only run `terraform
fmt`, `terraform validate` and `ansible-playbook --syntax-check`, with no
credentials. Evidence, REPORT.md, README.md, `packer/` and `scripts/` are excluded
from the trigger, so committing them after teardown can never re-create the
infrastructure. Evidence: `evidence/pipeline-run.png` (run 46788267111, the merge
of PR #41: green, apply 3 s, converge 28 s, job 59 s).

**Connection method: Option A, Ansible over SSM (`community.aws.aws_ssm`).**

The instances have no port 22 rule at all: the SSM agent on each instance opens an
outbound connection on 443, and the runner reaches it through Session Manager. The
connection authenticates with the same session-scoped AWS credentials the workflow
already uses for Terraform (the `staging` environment secrets), so there is no SSH
key to generate, store, rotate or leak, and file transfers are staged through the
existing Terraform state bucket. Option B, an ephemeral per-run key pair, is also
sanctioned, but it still needs port 22 reachable from a GitHub runner whose address
changes on every run, which in practice means a wide ingress rule, plus a cleanup
step that must never fail. SSM removes both problems, and the instance profile it
needs (`LabInstanceProfile`) was already required.

## 6. Golden AMI (Task 5)

- `packer/web.pkr.hcl` provisions with the same `ansible/site.yml` and the same
  role, overriding exactly one default (`build_tag=golden-ami`) so a page can tell
  which path produced the machine. A file provisioner also bakes `/baked.html`,
  which the role never creates, as a second, independent proof.
- `temporary_security_group_source_public_ip = true` limits Packer's temporary
  port 22 rule to the workstation's own public IP instead of 0.0.0.0/0; the build
  log shows `Authorizing access to port 22 from [<workstation IP>/32]`, and the
  temporary key pair and security group were deleted at the end of the build.
- `packer validate` prints "The configuration is valid."
- The build ran from the workstation (not the pipeline), and inside it the role
  reported `ok=8 changed=6 failed=0`, the same result as the first converge on a
  live host.
- Result: AMI `ami-063ec109143325010` (`acs730-a2-web-20261202-014055`), state
  `available`. Build time: **5 min 18 s** (`real 5m18.288s` in
  `evidence/packer-build.txt`). Image details: `evidence/ami-describe.json` and
  `evidence/golden-ami.png`.

## 7. Boot-to-ready timings (Task 6)

Both measurements use the same script (`scripts/boot-to-ready.sh`) and the same two
clock positions, written above the number in each evidence file:

- **Clock start:** `START=$(date +%s)` immediately before the command that asks
  AWS for the instance (`terraform apply` of a saved plan that only adds one
  instance, so no destroy or plan time is counted; `aws ec2 run-instances` for the
  golden AMI).
- **Clock stop:** the first `curl http://<instance>/` that returns HTTP 200.

| Path | Seconds | What the time includes |
|---|---|---|
| Terraform + Ansible (converge-on-boot) | **96** | launch, boot, SSM agent registration, the Ansible run over SSM (packages, user, directory, two templates, service start) |
| Golden AMI (Packer) | **27** | launch, boot, service start |

The golden instance served `Build: golden-ami` and `/baked.html`, so it came from
the image and was not configured after boot. Converge-on-boot took 69 seconds
longer, and almost none of that is Ansible logic: the packages were already present
on AL2023, so the time went on waiting for the SSM agent to register and on each
task's round trip through Session Manager (about 3 seconds per task in the pipeline
log).

## 8. Comparison (Task 7)

**Where the time moved, not vanished.** The golden AMI did not remove the
configuration work; it moved it to build time. The Packer build cost 318 seconds
once; each launch from it then saves 69 seconds (96 s versus 27 s). The image pays
for itself after five launches (318 / 69 = 4.6), and every launch after that is
pure gain. Converge-on-boot pays its 69 seconds again on every single instance, at
exactly the moment the instance is needed, which in an autoscaling group is when
the existing servers are already overloaded.

**How fast a patch reaches a running fleet.** With converge-on-boot a change to the
role is one merge: the pipeline converged both running servers in 28 seconds, and
the second converge proved it only touches what changed. With a golden AMI the same
change means a new 5-minute build and then replacing every instance (each new one
ready about 27 seconds after launch), so the fleet is patched by replacement, not in
place. That is slower per change but leaves no drift: every server is a copy of
one tested image.

**When the upstream package changes under you.** Converge-on-boot installs whatever
the mirror serves on the day an instance boots, so two servers launched a week apart
can differ, and a mirror outage means instances that boot but never become ready,
during a scale-out event when that hurts most. A golden AMI is frozen at build time:
the packages are the ones that were tested, and a launch has no dependency on the
mirror at all. The cost is that security updates released after the bake are not in
it until the next build, so the image needs a rebuild schedule.

**Autoscaling group versus a handful of long-lived boxes.** An autoscaling group
launches instances often, unattended and under load, so 27 seconds with no network
dependency is worth far more than the 5-minute build: golden AMI. A few long-lived
servers are launched rarely and changed often in place, so the build buys almost
nothing and the in-place converge is the faster way to change them: converge-on-boot.

**A team deploying dozens of times a day: golden AMI.** At that rate the build cost
is spread across many launches (it is repaid within five), every deployment is an
immutable, tested artifact that can be rolled back by launching the previous AMI,
and no deployment can fail because a mirror was slow. The image build becomes a
pipeline stage, and the Ansible role stays as the definition of what goes into it.

**A team deploying once a month: Ansible converge.** A monthly deployment never
repays a separate image pipeline, rebuild schedule and AMI cleanup. Converging the
existing servers from the same pipeline is one merge, keeps the playbook as readable
documentation of each server, and the second-run `changed=0` makes it safe to run
whenever something needs checking. I would still bake an image if that team had an
autoscaling group, because launch speed matters there regardless of how often they
deploy.

## 9. Cleanup (Task 8)

The golden test instance was terminated straight after its measurement. The AMI
was deregistered and its snapshot (`snap-046cbf0c72f7fd72a`) deleted as a separate
step, because deregistering leaves the snapshot billing and, once the AMI is gone,
`describe-images` can no longer show which snapshot belonged to it.
`terraform destroy` removed the security group and the three instances (4
resources), and `cleanup-check.sh` showed nothing left except the workstation's own
security group.

## 10. Conclusion

I would adopt the golden AMI, built from the same Ansible role in the pipeline,
because production web servers are launched in groups and by autoscaling, where a
27-second boot-to-ready with no package-mirror dependency matters more than a
5-minute build that pays for itself after five launches. The role stays the single
definition of the server: Packer runs it at build time, and the same role converges
any long-lived server in place. I would switch to converge-on-boot only for a few
long-lived servers whose configuration changes more often than they are relaunched.
