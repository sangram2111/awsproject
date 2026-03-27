data "aws_caller_identity" "current" {
  provider = aws.primary
}

# ──────────────────────────────────────────────
# VPC — Primary & Secondary
# ──────────────────────────────────────────────
module "vpc_primary" {
  source     = "./modules/vpc"
  providers  = { aws = aws.primary }
  project    = var.project_name
  region     = var.primary_region
  vpc_cidr   = var.primary_vpc_cidr
  az_count   = 2
}

module "vpc_secondary" {
  source     = "./modules/vpc"
  providers  = { aws = aws.secondary }
  project    = var.project_name
  region     = var.secondary_region
  vpc_cidr   = var.secondary_vpc_cidr
  az_count   = 2
}

# VPC Peering — primary requests, secondary accepts
resource "aws_vpc_peering_connection" "cross_region" {
  provider    = aws.primary
  vpc_id      = module.vpc_primary.vpc_id
  peer_vpc_id = module.vpc_secondary.vpc_id
  peer_region = var.secondary_region
  auto_accept = false
  tags = { Name = "${var.project_name}-cross-region-peer" }
}

resource "aws_vpc_peering_connection_accepter" "secondary" {
  provider                  = aws.secondary
  vpc_peering_connection_id = aws_vpc_peering_connection.cross_region.id
  auto_accept               = true
  tags = { Name = "${var.project_name}-cross-region-peer" }
}

resource "aws_route" "primary_to_secondary" {
  provider                  = aws.primary
  count                     = length(module.vpc_primary.private_route_table_ids)
  route_table_id            = module.vpc_primary.private_route_table_ids[count.index]
  destination_cidr_block    = var.secondary_vpc_cidr
  vpc_peering_connection_id = aws_vpc_peering_connection.cross_region.id
}

resource "aws_route" "secondary_to_primary" {
  provider                  = aws.secondary
  count                     = length(module.vpc_secondary.private_route_table_ids)
  route_table_id            = module.vpc_secondary.private_route_table_ids[count.index]
  destination_cidr_block    = var.primary_vpc_cidr
  vpc_peering_connection_id = aws_vpc_peering_connection.cross_region.id
}

# ──────────────────────────────────────────────
# ECR — Primary (replicated to secondary)
# ──────────────────────────────────────────────
module "ecr" {
  source           = "./modules/ecr"
  providers        = { aws.primary = aws.primary, aws.secondary = aws.secondary }
  project          = var.project_name
  secondary_region = var.secondary_region
}

# ──────────────────────────────────────────────
# ECS — Primary & Secondary
# ──────────────────────────────────────────────
module "ecs_primary" {
  source          = "./modules/ecs"
  providers       = { aws = aws.primary }
  project         = var.project_name
  region          = var.primary_region
  vpc_id          = module.vpc_primary.vpc_id
  public_subnets  = module.vpc_primary.public_subnet_ids
  private_subnets = module.vpc_primary.private_subnet_ids
  container_port  = var.container_port
  ecr_repo_url    = module.ecr.primary_repo_url
  image_tag       = var.app_image_tag
}

module "ecs_secondary" {
  source          = "./modules/ecs"
  providers       = { aws = aws.secondary }
  project         = var.project_name
  region          = var.secondary_region
  vpc_id          = module.vpc_secondary.vpc_id
  public_subnets  = module.vpc_secondary.public_subnet_ids
  private_subnets = module.vpc_secondary.private_subnet_ids
  container_port  = var.container_port
  ecr_repo_url    = module.ecr.secondary_repo_url
  image_tag       = var.app_image_tag
}

# ──────────────────────────────────────────────
# CI/CD Pipeline
# ──────────────────────────────────────────────
module "cicd" {
  source              = "./modules/cicd"
  providers           = { aws.primary = aws.primary, aws.secondary = aws.secondary }
  project             = var.project_name
  primary_region      = var.primary_region
  secondary_region    = var.secondary_region
  account_id          = data.aws_caller_identity.current.account_id
  github_owner        = var.github_owner
  github_repo         = var.github_repo
  github_branch       = var.github_branch
  github_token        = var.github_token
  ecr_repo_url        = module.ecr.primary_repo_url
  ecr_secondary_url   = module.ecr.secondary_repo_url
  ecs_cluster_name    = module.ecs_primary.cluster_name
  ecs_service_name    = module.ecs_primary.service_name
  ecs_cluster_sec     = module.ecs_secondary.cluster_name
  ecs_service_sec     = module.ecs_secondary.service_name
  notification_email  = var.notification_email
  container_port      = var.container_port
}

# ──────────────────────────────────────────────
# Monitoring & Alerts
# ──────────────────────────────────────────────
module "monitoring_primary" {
  source             = "./modules/monitoring"
  providers          = { aws = aws.primary }
  project            = var.project_name
  region             = var.primary_region
  ecs_cluster_name   = module.ecs_primary.cluster_name
  ecs_service_name   = module.ecs_primary.service_name
  alb_arn_suffix     = module.ecs_primary.alb_arn_suffix
  tg_arn_suffix      = module.ecs_primary.tg_arn_suffix
  notification_email = var.notification_email
}

module "monitoring_secondary" {
  source             = "./modules/monitoring"
  providers          = { aws = aws.secondary }
  project            = var.project_name
  region             = var.secondary_region
  ecs_cluster_name   = module.ecs_secondary.cluster_name
  ecs_service_name   = module.ecs_secondary.service_name
  alb_arn_suffix     = module.ecs_secondary.alb_arn_suffix
  tg_arn_suffix      = module.ecs_secondary.tg_arn_suffix
  notification_email = var.notification_email
}
