# -----------------------------------------------
# raceday-mcp（keiba-race-agent の読むだけの MCP サーバー）
# -----------------------------------------------
# claude.ai のカスタムコネクタから mcp.i-tk.dev/mcp を使う。Access（self_hosted + Managed OAuth）が
# OAuth の認可サーバーになり、オリジン（ingress-nginx → raceday-mcp の Pod）は Cf-Access-Jwt-Assertion を毎回検証する。
# 構成の根拠は keiba-race-agent の change raceday-mcp の design.md「スパイクの結果（2026-12-26）」と D5。
# オリジンの JWT の検証が入ったイメージより前に、ここ（DNS）と manifests/ingress/raceday-mcp.yaml を apply/push しない。

locals {
  raceday_mcp_hostname = "mcp.i-tk.dev"

  # ダッシュボードで作った既存の再利用可能なポリシー（本人のメールだけを許可）
  access_emails_policy_name = "Emails"

  # claude.ai のカスタムコネクタの OAuth の戻り先（DCR で登録される redirect_uri）
  claude_connector_redirect_uris = [
    "https://claude.ai/api/mcp/auth_callback",
    "https://claude.com/api/mcp/auth_callback",
  ]

  access_emails_policy_ids = [
    for p in data.cloudflare_zero_trust_access_policies.all.result : p.id
    if p.name == local.access_emails_policy_name
  ]
}

data "cloudflare_zero_trust_access_policies" "all" {
  provider = cloudflare.zero_trust

  account_id = var.cloudflare_account_id
}

check "access_emails_policy_exists" {
  assert {
    condition     = length(local.access_emails_policy_ids) == 1
    error_message = "再利用可能な Access ポリシー \"${local.access_emails_policy_name}\" がちょうど1つ見つかりません。"
  }
}

# 他の Web サービス（dns.tf の web）と同じく、自宅の IP への A レコード（proxied）で ingress-nginx に届ける
resource "cloudflare_dns_record" "raceday_mcp" {
  zone_id = local.zone_id
  name    = local.raceday_mcp_hostname
  type    = "A"
  content = var.home_ip
  proxied = true
  ttl     = 1 # proxied 有効時は automatic（1）
}

resource "cloudflare_zero_trust_access_application" "raceday_mcp" {
  provider = cloudflare.zero_trust

  account_id = var.cloudflare_account_id
  name       = "raceday-mcp"
  # "mcp"（MCP server の種類）では、Access が tools/call をオリジンに通さなかった（2026-12-26 のスパイク）。
  # Managed OAuth は self_hosted でも使え、オリジンには同じく Cf-Access-Jwt-Assertion が付く。
  type   = "self_hosted"
  domain = local.raceday_mcp_hostname

  destinations = [{
    type = "public"
    uri  = local.raceday_mcp_hostname
  }]

  policies = [{
    id         = one(local.access_emails_policy_ids)
    precedence = 1
  }]

  # Managed OAuth: Access が OAuth の認可サーバーになり、claude.ai が DCR でクライアント登録する
  oauth_configuration = {
    enabled = true
    dynamic_client_registration = {
      enabled      = true
      allowed_uris = local.claude_connector_redirect_uris
      # 本番は claude.ai / claude.com だけ（スパイクで使った localhost の MCP Inspector は許可しない）
      allow_any_on_localhost = false
    }
    # 既定のままでは expires_in が 6 でリフレッシュトークンも出ず、tools/call の前にトークンが切れた（スパイク）。
    # 短いアクセストークン + 長いグラントのセッション（2週間。2026-12-26 に利用者が承認）。
    grant = {
      access_token_lifetime = "15m"
      session_duration      = "336h"
    }
  }
}

output "raceday_mcp_access" {
  description = "raceday-mcp の Access アプリケーション（manifests/raceday/values.yaml の mcp.access に入れる値）"
  value = {
    hostname = local.raceday_mcp_hostname
    aud      = cloudflare_zero_trust_access_application.raceday_mcp.aud
  }
}
