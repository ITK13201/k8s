## Purpose

keiba-race-agent の当日処理の結果を読むだけの MCP サーバー(raceday-mcp)を、Cloudflare Access(Managed OAuth)の後ろの `mcp.i-tk.dev` で claude.ai のカスタムコネクタに公開する。

## ADDED Requirements

### Requirement: Cloudflare Access の後ろで公開されること

`mcp.i-tk.dev` は Terraform で管理する Cloudflare Access のアプリケーション(`self_hosted`、Managed OAuth、DCR の戻り先は claude.ai と claude.com だけ、アクセストークン 15m・グラントのセッション 336h)で保護されること。DNS レコードも Terraform で管理すること。

#### Scenario: plan に出る
- **WHEN** `terraform -chdir=terraform/cloudflare plan` を実行する
- **THEN** `cloudflare_dns_record.raceday_mcp` と `cloudflare_zero_trust_access_application.raceday_mcp` が作られ、Access のアプリケーションは `type = "self_hosted"`・`oauth_configuration.grant` の `access_token_lifetime = "15m"`・`session_duration = "336h"` である

#### Scenario: ログインしていないリクエスト
- **WHEN** ログインせずに `https://mcp.i-tk.dev/mcp` に POST する
- **THEN** Access が 401 を返し、オリジンには届かない

### Requirement: Ingress が raceday-mcp の Service に届けること

`manifests/ingress/raceday-mcp.yaml` は `mcp.i-tk.dev` を namespace `raceday` の Service `raceday-mcp` のポート `http` に届け、cert-manager の TLS を使うこと。

#### Scenario: kustomize build
- **WHEN** `kustomize build manifests/ingress/` を実行する
- **THEN** host `mcp.i-tk.dev`・namespace `raceday`・backend `raceday-mcp`/`http` の Ingress がある

### Requirement: 本番の values で MCP サーバーを有効にすること

`manifests/raceday/values.yaml` は `mcp.enabled: true`、`mcp.image.tag`、`mcp.allowedHosts: [mcp.i-tk.dev]`、`mcp.access.teamDomain`・`mcp.access.audience`(Terraform の出力の AUD)を持ち、認証を無効にする値を持たないこと。

#### Scenario: kustomize build
- **WHEN** Chart 0.2.0 の公開後に `kustomize build --enable-helm manifests/raceday/` を実行する
- **THEN** CronJob・ConfigMap・PVC・ExternalSecret に加えて Deployment `raceday-mcp` と Service `raceday-mcp` が出て、Deployment の PVC は `readOnly: true`、環境変数に `RACEDAY_MCP_AUTH_DISABLED` が無い

#### Scenario: Cloudflare を通さないアクセス
- **WHEN** 配置の後に `kubectl port-forward -n raceday svc/raceday-mcp` で直接 `/mcp` に POST する
- **THEN** 401 が返る(`Cf-Access-Jwt-Assertion` が無い)
