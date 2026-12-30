# 3-tier IaC pipeline (Jenkins + Terraform + Ansible, AWS)

Flow: IAM -> Networking -> Core -> App Config -> Monitoring (destroy runs in reverse).

- Web tier: public load balancer
- App tier: autoscaling EC2 in private subnets
- Data tier: PostgreSQL (RDS) in isolated subnets

## Setup
1. Jenkins agent needs Terraform 1.10+, AWS CLI and git. It must run on EC2 with an instance role allowed to `sts:AssumeRole` the deploy roles.
2. Jenkins plugins: Pipeline, Git, Timestamper.
3. Run `scripts/bootstrap.sh ap-south-1` once and note the bucket name.
3a. As an AWS admin, once per environment: `cd bootstrap`, `terraform init`, `terraform workspace new dev` (repeat for qa and prod), then `terraform apply` with env, region, state_bucket and jenkins_agent_role_arn. Keep the local state file safe. Use the output as DEPLOY_ROLE_ARN.
4. Push this folder to Git, create a Pipeline job "from SCM", path `Jenkinsfile`.
5. Run it once so Jenkins loads the parameters, then run with ACTION=apply and STATE_BUCKET set.
6. Confirm the alert email subscription.

## Notes
- NAT gateway, load balancer, EC2 and RDS cost money. Destroy dev when idle.
- prod has RDS deletion protection, so destroy will fail there until you turn it off.
- Before real production: add HTTPS, and a tfsec/Checkov scan stage.
- The app role can read the DB master secret, but the placeholder app does not use it. Create a lower-privilege DB user for a real app.
- On a new environment, `plan` only works for the iam and networking stacks.

## Access
| Role | Can do |
|---|---|
| jenkins-deploy-three-tier-ENV | Build and destroy the stacks |
| three-tier-ENV-app | SSM, CloudWatch, read playbooks and the DB secret |
| three-tier-ENV-viewer | Read-only (MFA required) |
| three-tier-ENV-operator | Read-only plus shell on app servers (MFA required) |

The deploy role limits IAM tightly, but its service permissions (EC2, RDS, SSM and so on) are broad within the region. Put prod in a separate AWS account and tighten with IAM Access Analyzer.

## Environments
| | dev | qa | prod |
|---|---|---|---|
| VPC | 10.0.0.0/16 | 10.1.0.0/16 | 10.2.0.0/16 |
| App servers | 1-2 t3.micro | 1-3 t3.small | 2-6 t3.medium |
| Database | micro, single zone | small, single zone | medium, two zones |
| Backups (days) | 1 | 3 | 7 |
| NAT gateways | 1 | 1 | 2 |

Promote the same commit: dev, then qa, then prod. Prod applies only from `main`, needs a `release-managers` approver and cannot be destroyed by the pipeline. Jenkins administrators can still approve.
