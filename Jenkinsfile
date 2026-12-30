pipeline {
  agent any
  options { disableConcurrentBuilds(); timestamps() }
  parameters {
    choice(name: 'ENVIRONMENT', choices: ['dev', 'qa', 'prod'])
    choice(name: 'ACTION', choices: ['plan', 'apply', 'destroy'])
        string(name: 'AWS_REGION', defaultValue: 'ap-southeast-2')
    string(name: 'STATE_BUCKET', defaultValue: '', description: 'From scripts/bootstrap.sh')
    string(name: 'DEPLOY_ROLE_ARN', defaultValue: '', description: 'From bootstrap/')
    string(name: 'ALERT_EMAIL', defaultValue: '', description: 'Alarm recipient')
  }
  environment {
    AWS_CONFIG_FILE      = "${env.WORKSPACE}/.aws-config"
    AWS_PROFILE          = 'deploy'
    TF_IN_AUTOMATION     = 'true'
    TF_VAR_env           = "${params.ENVIRONMENT}"
    TF_VAR_region        = "${params.AWS_REGION}"
    TF_VAR_state_bucket  = "${params.STATE_BUCKET}"
    TF_VAR_alert_email   = "${params.ALERT_EMAIL}"
  }
  stages {
    stage('Validate') {
      steps {
        script { if (!params.STATE_BUCKET) { error 'STATE_BUCKET is required' } }
        script { if (!params.DEPLOY_ROLE_ARN) { error 'DEPLOY_ROLE_ARN is required' } }
        writeFile file: '.aws-config', text: "[profile deploy]\nrole_arn = ${params.DEPLOY_ROLE_ARN}\ncredential_source = Ec2InstanceMetadata\nregion = ${params.AWS_REGION}\n"
        script {
          if (params.ENVIRONMENT == 'prod') {
            if (params.ACTION == 'destroy') { error 'Destroying prod from the pipeline is blocked' }
            if (params.ACTION == 'apply' && !env.GIT_BRANCH?.endsWith('main')) { error 'Prod deploys only from main' }
          }
        }
        sh 'terraform fmt -check -recursive stacks'
      }
    }
    stage('IAM')        { when { expression { params.ACTION != 'destroy' } }; steps { script { deploy('iam') } } }
    stage('Networking') { when { expression { params.ACTION != 'destroy' } }; steps { script { deploy('networking') } } }
    stage('Core')       { when { expression { params.ACTION != 'destroy' } }; steps { script { deploy('core') } } }
    stage('App Config') { when { expression { params.ACTION != 'destroy' } }; steps { script { deploy('app-config') } } }
    stage('Monitoring') { when { expression { params.ACTION != 'destroy' } }; steps { script { deploy('monitoring') } } }
    stage('Destroy') {
      when { expression { params.ACTION == 'destroy' } }
      steps {
        script {
          input message: "DESTROY all of ${params.ENVIRONMENT}?", ok: 'Destroy'
          ['monitoring', 'app-config', 'core', 'networking', 'iam'].each { s ->
            init(s)
            sh "terraform -chdir=stacks/${s} destroy -input=false -auto-approve"
          }
        }
      }
    }
  }
}

def init(String stack) {
  sh """terraform -chdir=stacks/${stack} init -input=false -reconfigure \
    -backend-config=bucket=${params.STATE_BUCKET} \
    -backend-config=key=${params.ENVIRONMENT}/${stack}.tfstate \
    -backend-config=region=${params.AWS_REGION}"""
}

def deploy(String stack) {
  init(stack)
  sh "terraform -chdir=stacks/${stack} validate"
  // exit codes: 0 = no changes, 1 = error, 2 = changes
  def rc = sh(returnStatus: true,
    script: "terraform -chdir=stacks/${stack} plan -input=false -detailed-exitcode -out=tfplan")
  if (rc == 1) { error "Plan failed: ${stack}" }
  if (rc == 2 && params.ACTION == 'apply') {
    input message: "Apply ${stack} to ${params.ENVIRONMENT}?",
      submitter: params.ENVIRONMENT == 'prod' ? 'release-managers' : ''

    sh "terraform -chdir=stacks/${stack} apply -input=false tfplan"
  }
}
