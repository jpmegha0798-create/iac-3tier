#!/bin/bash
set -ex
dnf install -y git fontconfig java-21-amazon-corretto dnf-plugins-core wget
dnf config-manager --add-repo https://rpm.releases.hashicorp.com/AmazonLinux/hashicorp.repo
dnf install -y terraform
wget -O /etc/yum.repos.d/jenkins.repo https://pkg.jenkins.io/rpm-stable/jenkins.repo
dnf install -y jenkins
systemctl enable --now jenkins