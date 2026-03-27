terraform {
  required_providers {
    aws = { source = "hashicorp/aws", configuration_aliases = [aws.primary, aws.secondary] }
  }
}

variable "project"            { type = string }
variable "primary_region"     { type = string }
variable "secondary_region"   { type = string }
variable "account_id"         { type = string }
variable "github_owner"       { type = string }
variable "github_repo"        { type = string }
variable "github_branch"      { type = string }
variable "github_token" {
  type      = string
  sensitive = true
}
variable "ecr_repo_url"       { type = string }
variable "ecr_secondary_url"  { type = string }
variable "ecs_cluster_name"   { type = string }
variable "ecs_service_name"   { type = string }
variable "ecs_cluster_sec"    { type = string }
variable "ecs_service_sec"    { type = string }
variable "notification_email" { type = string }
variable "container_port"     { type = number }

# ── Artifact Buckets (both regions) ──
resource "aws_s3_bucket" "artifact_primary" {
  provider      = aws.primary
  bucket_prefix = "${var.project}-artifact-primary-"
  force_destroy = true
}

resource "aws_s3_bucket" "artifact_secondary" {
  provider      = aws.secondary
  bucket_prefix = "${var.project}-artifact-secondary-"
  force_destroy = true
}

# ── GitHub Connection ──
resource "aws_codestarconnections_connection" "github" {
  provider      = aws.primary
  name          = "${var.project}-github"
  provider_type = "GitHub"
}

# ── CodeBuild ──
resource "aws_iam_role" "codebuild" {
  provider    = aws.primary
  name_prefix = "${var.project}-cb-"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{ Action = "sts:AssumeRole", Effect = "Allow", Principal = { Service = "codebuild.amazonaws.com" } }]
  })
}

resource "aws_iam_role_policy" "codebuild" {
  provider = aws.primary
  role     = aws_iam_role.codebuild.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      { Effect = "Allow", Action = ["logs:*"], Resource = "*" },
      { Effect = "Allow", Action = ["s3:GetObject", "s3:PutObject", "s3:GetBucketLocation"], Resource = ["${aws_s3_bucket.artifact_primary.arn}/*", "${aws_s3_bucket.artifact_secondary.arn}/*"] },
      { Effect = "Allow", Action = ["ecr:*"], Resource = "*" },
      { Effect = "Allow", Action = ["ecs:*"], Resource = "*" },
      { Effect = "Allow", Action = ["sts:GetServiceBearerToken"], Resource = "*" },
    ]
  })
}

resource "aws_codebuild_project" "build" {
  provider     = aws.primary
  name         = "${var.project}-build"
  service_role = aws_iam_role.codebuild.arn

  artifacts { type = "CODEPIPELINE" }

  source {
    type      = "CODEPIPELINE"
    buildspec = "buildspec.yml"
  }

  environment {
    compute_type    = "BUILD_GENERAL1_SMALL"
    image           = "aws/codebuild/amazonlinux2-x86_64-standard:5.0"
    type            = "LINUX_CONTAINER"
    privileged_mode = true

    environment_variable {
      name  = "ECR_REPO_URL"
      value = var.ecr_repo_url
    }
    environment_variable {
      name  = "ECR_SECONDARY_URL"
      value = var.ecr_secondary_url
    }
    environment_variable {
      name  = "AWS_ACCOUNT_ID"
      value = var.account_id
    }
    environment_variable {
      name  = "PRIMARY_REGION"
      value = var.primary_region
    }
    environment_variable {
      name  = "SECONDARY_REGION"
      value = var.secondary_region
    }
    environment_variable {
      name  = "CONTAINER_NAME"
      value = "${var.project}-app"
    }
    environment_variable {
      name  = "CONTAINER_PORT"
      value = tostring(var.container_port)
    }
  }
}

# ── CodePipeline IAM ──
resource "aws_iam_role" "pipeline" {
  provider    = aws.primary
  name_prefix = "${var.project}-pl-"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{ Action = "sts:AssumeRole", Effect = "Allow", Principal = { Service = "codepipeline.amazonaws.com" } }]
  })
}

resource "aws_iam_role_policy" "pipeline" {
  provider = aws.primary
  role     = aws_iam_role.pipeline.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      { Effect = "Allow", Action = ["s3:*"], Resource = ["${aws_s3_bucket.artifact_primary.arn}/*", "${aws_s3_bucket.artifact_primary.arn}", "${aws_s3_bucket.artifact_secondary.arn}/*", "${aws_s3_bucket.artifact_secondary.arn}"] },
      { Effect = "Allow", Action = ["codebuild:*"], Resource = aws_codebuild_project.build.arn },
      { Effect = "Allow", Action = ["ecs:*", "iam:PassRole"], Resource = "*" },
      { Effect = "Allow", Action = ["codestar-connections:UseConnection"], Resource = aws_codestarconnections_connection.github.arn },
      { Effect = "Allow", Action = ["sns:Publish"], Resource = "*" },
    ]
  })
}

# ── SNS for Approval ──
resource "aws_sns_topic" "approval" {
  provider = aws.primary
  name     = "${var.project}-pipeline-approval"
}

resource "aws_sns_topic_subscription" "approval_email" {
  provider  = aws.primary
  topic_arn = aws_sns_topic.approval.arn
  protocol  = "email"
  endpoint  = var.notification_email
}

# ── CodePipeline ──
# Source → Build → Stage Deploy → Manual Approval → Prod Deploy (both regions)
resource "aws_codepipeline" "this" {
  provider = aws.primary
  name     = "${var.project}-pipeline"
  role_arn = aws_iam_role.pipeline.arn

  artifact_store {
    location = aws_s3_bucket.artifact_primary.bucket
    type     = "S3"
    region   = var.primary_region
  }

  artifact_store {
    location = aws_s3_bucket.artifact_secondary.bucket
    type     = "S3"
    region   = var.secondary_region
  }

  # Stage 1: Source
  stage {
    name = "Source"
    action {
      name             = "GitHub"
      category         = "Source"
      owner            = "AWS"
      provider         = "CodeStarSourceConnection"
      version          = "1"
      output_artifacts = ["source_output"]
      configuration = {
        ConnectionArn    = aws_codestarconnections_connection.github.arn
        FullRepositoryId = "${var.github_owner}/${var.github_repo}"
        BranchName       = var.github_branch
      }
    }
  }

  # Stage 2: Build (docker build + push to ECR)
  stage {
    name = "Build"
    action {
      name             = "Build"
      category         = "Build"
      owner            = "AWS"
      provider         = "CodeBuild"
      version          = "1"
      input_artifacts  = ["source_output"]
      output_artifacts = ["build_output"]
      configuration    = { ProjectName = aws_codebuild_project.build.name }
    }
  }

  # Stage 3: Deploy to Staging (primary region)
  stage {
    name = "Staging"
    action {
      name            = "DeployStaging"
      category        = "Deploy"
      owner           = "AWS"
      provider        = "ECS"
      version         = "1"
      input_artifacts = ["build_output"]
      configuration = {
        ClusterName = var.ecs_cluster_name
        ServiceName = var.ecs_service_name
      }
    }
  }

  # Stage 4: Manual Approval
  stage {
    name = "Approval"
    action {
      name     = "ManualApproval"
      category = "Approval"
      owner    = "AWS"
      provider = "Manual"
      version  = "1"
      configuration = {
        NotificationArn = aws_sns_topic.approval.arn
        CustomData      = "Please review the staging deployment and approve for production."
      }
    }
  }

  # Stage 5: Production Deploy (both regions)
  stage {
    name = "Production"
    action {
      name            = "DeployProd-Primary"
      category        = "Deploy"
      owner           = "AWS"
      provider        = "ECS"
      version         = "1"
      input_artifacts = ["build_output"]
      region          = var.primary_region
      configuration = {
        ClusterName = var.ecs_cluster_name
        ServiceName = var.ecs_service_name
      }
    }
    action {
      name            = "DeployProd-Secondary"
      category        = "Deploy"
      owner           = "AWS"
      provider        = "ECS"
      version         = "1"
      input_artifacts = ["build_output"]
      region          = var.secondary_region
      configuration = {
        ClusterName = var.ecs_cluster_sec
        ServiceName = var.ecs_service_sec
      }
    }
  }
}

output "pipeline_name" { value = aws_codepipeline.this.name }
