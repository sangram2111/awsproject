output "primary_alb_dns" {
  value = module.ecs_primary.alb_dns
}

output "secondary_alb_dns" {
  value = module.ecs_secondary.alb_dns
}

output "ecr_primary_url" {
  value = module.ecr.primary_repo_url
}

output "ecr_secondary_url" {
  value = module.ecr.secondary_repo_url
}

output "pipeline_name" {
  value = module.cicd.pipeline_name
}
