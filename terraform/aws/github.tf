# OIDC: GitHub demuestra quien es y AWS le presta permisos durante una hora.
# No hay claves de AWS guardadas en GitHub.
resource "aws_iam_openid_connect_provider" "github" {
  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
}

data "aws_iam_policy_document" "front_assume" {
  for_each = local.environments
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github.arn]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }
    # Solo ese repositorio y solo su entorno de GitHub con el mismo nombre.
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = ["repo:${var.frontend_repo}:environment:${each.key}"]
    }
  }
}

resource "aws_iam_role" "front_deploy" {
  for_each           = local.environments
  name               = "bidnow-front-deploy-${each.key}"
  assume_role_policy = data.aws_iam_policy_document.front_assume[each.key].json
}

data "aws_iam_policy_document" "front_deploy" {
  for_each = local.environments
  statement {
    actions   = ["s3:ListBucket"]
    resources = [aws_s3_bucket.front[each.key].arn]
  }
  statement {
    actions   = ["s3:PutObject", "s3:DeleteObject"]
    resources = ["${aws_s3_bucket.front[each.key].arn}/*"]
  }
  statement {
    actions   = ["cloudfront:CreateInvalidation"]
    resources = [aws_cloudfront_distribution.main[each.key].arn]
  }
}

resource "aws_iam_role_policy" "front_deploy" {
  for_each = local.environments
  role     = aws_iam_role.front_deploy[each.key].id
  policy   = data.aws_iam_policy_document.front_deploy[each.key].json
}
