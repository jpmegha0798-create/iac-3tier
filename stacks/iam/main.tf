data "aws_caller_identity" "me" {}

locals {
  account  = data.aws_caller_identity.me.account_id
  boundary = "arn:aws:iam::${local.account}:policy/boundary-${local.name}"

  people_trust = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { AWS = "arn:aws:iam::${local.account}:root" }
      Action    = "sts:AssumeRole"
      Condition = { Bool = { "aws:MultiFactorAuthPresent" = "true" } }
    }]
  })
}

# Identity for the app servers
resource "aws_iam_role" "app" {
  name                 = "${local.name}-app"
  permissions_boundary = local.boundary
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "app" {
  for_each   = toset(["AmazonSSMManagedInstanceCore", "CloudWatchAgentServerPolicy"])
  role       = aws_iam_role.app.name
  policy_arn = "arn:aws:iam::aws:policy/${each.value}"
}

resource "aws_iam_role_policy" "artifacts" {
  name = "read-artifacts"
  role = aws_iam_role.app.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["s3:GetObject", "s3:ListBucket"]
      Resource = ["arn:aws:s3:::${local.name}-artifacts-*"]
    }]
  })
}

resource "aws_iam_instance_profile" "app" {
  name = "${local.name}-app"
  role = aws_iam_role.app.name
}

# Identities for people: read-only viewer, and operator who can also open a shell on app servers
resource "aws_iam_role" "people" {
  for_each             = toset(["viewer", "operator"])
  name                 = "${local.name}-${each.key}"
  permissions_boundary = local.boundary
  assume_role_policy   = local.people_trust
}

resource "aws_iam_role_policy_attachment" "people" {
  for_each   = aws_iam_role.people
  role       = each.value.name
  policy_arn = "arn:aws:iam::aws:policy/ReadOnlyAccess"
}

resource "aws_iam_role_policy" "operator" {
  name = "shell-on-app-servers"
  role = aws_iam_role.people["operator"].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect    = "Allow"
        Action    = "ssm:StartSession"
        Resource  = "arn:aws:ec2:${var.region}:${local.account}:instance/*"
        Condition = { StringEquals = { "ssm:resourceTag/Role" = "${local.name}-app" } }
      },
      {
        Effect   = "Allow"
        Action   = ["ssm:TerminateSession", "ssm:ResumeSession"]
        Resource = "arn:aws:ssm:*:${local.account}:session/$${aws:userid}-*"
      }
    ]
  })
}

output "instance_profile_arn" { value = aws_iam_instance_profile.app.arn }
output "app_role_name" { value = aws_iam_role.app.name }
