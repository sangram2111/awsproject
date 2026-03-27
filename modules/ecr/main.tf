terraform {
  required_providers {
    aws = { source = "hashicorp/aws", configuration_aliases = [aws.primary, aws.secondary] }
  }
}

variable "project"          { type = string }
variable "secondary_region" { type = string }

# Primary ECR repo
resource "aws_ecr_repository" "primary" {
  provider             = aws.primary
  name                 = "${var.project}-app"
  image_tag_mutability = "MUTABLE"
  force_delete         = true
  image_scanning_configuration { scan_on_push = true }
}

# Secondary ECR repo
resource "aws_ecr_repository" "secondary" {
  provider             = aws.secondary
  name                 = "${var.project}-app"
  image_tag_mutability = "MUTABLE"
  force_delete         = true
  image_scanning_configuration { scan_on_push = true }
}

# Replication config — replicate primary → secondary
resource "aws_ecr_replication_configuration" "this" {
  provider = aws.primary
  replication_configuration {
    rule {
      destination {
        region      = var.secondary_region
        registry_id = aws_ecr_repository.primary.registry_id
      }
      repository_filter {
        filter      = "${var.project}-app"
        filter_type = "PREFIX_MATCH"
      }
    }
  }
}

output "primary_repo_url"  { value = aws_ecr_repository.primary.repository_url }
output "secondary_repo_url" { value = aws_ecr_repository.secondary.repository_url }
output "primary_repo_arn"   { value = aws_ecr_repository.primary.arn }
