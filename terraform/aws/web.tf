# Un dominio por entorno, con HTTPS gratis (xxxx.cloudfront.net):
#   /v1/* y /ws/*  -> backend en Kubernetes
#   /images/*      -> fotos en S3
#   lo demas       -> front en S3
# Al compartir dominio, el navegador no necesita CORS.

resource "aws_s3_bucket" "front" {
  for_each      = local.environments
  bucket        = "bidnow-front-${each.key}-${local.account_id}"
  force_destroy = true # se puede regenerar desde el pipeline
}

resource "aws_s3_bucket" "images" {
  for_each = local.environments
  bucket   = "bidnow-images-${each.key}-${local.account_id}"
}

locals {
  buckets = merge(
    { for e, b in aws_s3_bucket.front : "front-${e}" => { bucket = b, env = e } },
    { for e, b in aws_s3_bucket.images : "images-${e}" => { bucket = b, env = e } },
  )
}

resource "aws_s3_bucket_public_access_block" "front" {
  for_each                = local.environments
  bucket                  = aws_s3_bucket.front[each.key].id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_public_access_block" "images" {
  for_each                = local.environments
  bucket                  = aws_s3_bucket.images[each.key].id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# Los buckets son privados: solo los lee la distribucion de CloudFront de su entorno.
data "aws_iam_policy_document" "web" {
  for_each = local.buckets
  statement {
    actions   = ["s3:GetObject"]
    resources = ["${each.value.bucket.arn}/*"]
    principals {
      type        = "Service"
      identifiers = ["cloudfront.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "AWS:SourceArn"
      values   = [aws_cloudfront_distribution.main[each.value.env].arn]
    }
  }
}

resource "aws_s3_bucket_policy" "web" {
  for_each = local.buckets
  bucket   = each.value.bucket.id
  policy   = data.aws_iam_policy_document.web[each.key].json
}

resource "aws_cloudfront_origin_access_control" "s3" {
  name                              = "bidnow-s3"
  origin_access_control_origin_type = "s3"
  signing_behavior                  = "always"
  signing_protocol                  = "sigv4"
}

data "aws_cloudfront_cache_policy" "optimized" {
  name = "Managed-CachingOptimized"
}

data "aws_cloudfront_cache_policy" "disabled" {
  name = "Managed-CachingDisabled"
}

data "aws_cloudfront_origin_request_policy" "all_viewer_except_host" {
  name = "Managed-AllViewerExceptHostHeader"
}

# React decide la pagina en el navegador: /login no existe en S3 y debe servir index.html.
resource "aws_cloudfront_function" "spa" {
  name    = "bidnow-spa"
  runtime = "cloudfront-js-2.0"
  code    = <<-JS
    function handler(event) {
      var request = event.request;
      if (!request.uri.split('/').pop().includes('.')) request.uri = '/index.html';
      return request;
    }
  JS
}

resource "aws_cloudfront_distribution" "main" {
  for_each            = local.environments
  comment             = "bidnow-${each.key}"
  enabled             = true
  default_root_object = "index.html"
  price_class         = "PriceClass_100"

  origin {
    origin_id                = "front"
    domain_name              = aws_s3_bucket.front[each.key].bucket_regional_domain_name
    origin_access_control_id = aws_cloudfront_origin_access_control.s3.id
  }

  origin {
    origin_id                = "images"
    domain_name              = aws_s3_bucket.images[each.key].bucket_regional_domain_name
    origin_access_control_id = aws_cloudfront_origin_access_control.s3.id
  }

  # Entre CloudFront y la maquina el trafico va por HTTP. Con dominio propio, usar HTTPS.
  origin {
    origin_id   = "backend"
    domain_name = aws_eip.node.public_dns
    custom_origin_config {
      http_port              = 80
      https_port             = 443
      origin_protocol_policy = "http-only"
      origin_ssl_protocols   = ["TLSv1.2"]
    }
    custom_header {
      name  = "X-Bidnow-Env"
      value = each.key
    }
  }

  default_cache_behavior {
    target_origin_id       = "front"
    viewer_protocol_policy = "redirect-to-https"
    allowed_methods        = ["GET", "HEAD"]
    cached_methods         = ["GET", "HEAD"]
    cache_policy_id        = data.aws_cloudfront_cache_policy.optimized.id
    compress               = true
    function_association {
      event_type   = "viewer-request"
      function_arn = aws_cloudfront_function.spa.arn
    }
  }

  ordered_cache_behavior {
    path_pattern           = "/images/*"
    target_origin_id       = "images"
    viewer_protocol_policy = "redirect-to-https"
    allowed_methods        = ["GET", "HEAD"]
    cached_methods         = ["GET", "HEAD"]
    cache_policy_id        = data.aws_cloudfront_cache_policy.optimized.id
  }

  dynamic "ordered_cache_behavior" {
    for_each = ["/v1/*", "/ws/*"]
    content {
      path_pattern             = ordered_cache_behavior.value
      target_origin_id         = "backend"
      viewer_protocol_policy   = "https-only"
      allowed_methods          = ["GET", "HEAD", "OPTIONS", "PUT", "POST", "PATCH", "DELETE"]
      cached_methods           = ["GET", "HEAD"]
      cache_policy_id          = data.aws_cloudfront_cache_policy.disabled.id
      origin_request_policy_id = data.aws_cloudfront_origin_request_policy.all_viewer_except_host.id
    }
  }

  restrictions {
    geo_restriction {
      restriction_type = "none"
    }
  }

  viewer_certificate {
    cloudfront_default_certificate = true
  }
}
