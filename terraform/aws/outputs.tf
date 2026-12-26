output "node_ip" {
  value = aws_eip.node.public_ip
}

output "urls" {
  value = { for e, d in aws_cloudfront_distribution.main : e => "https://${d.domain_name}" }
}

output "db_host" {
  value = aws_db_instance.mysql.address
}

# Variables que hay que crear en cada entorno del repositorio del front.
output "github_front_variables" {
  value = {
    for e in local.environments : e => {
      AWS_REGION      = var.region
      AWS_ROLE_ARN    = aws_iam_role.front_deploy[e].arn
      S3_BUCKET       = aws_s3_bucket.front[e].bucket
      CLOUDFRONT_ID   = aws_cloudfront_distribution.main[e].id
      PUBLIC_BASE_URL = "https://${aws_cloudfront_distribution.main[e].domain_name}"
    }
  }
}
