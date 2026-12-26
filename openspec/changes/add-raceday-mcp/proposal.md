## Why

keiba-race-agent の当日処理(raceday)が PVC に書いた結果(当日情報の反映・期待値・購入額の目安・下見と確定の記録)と前日のレポートを、スマホの Claude アプリ(claude.ai のカスタムコネクタ)から聞けるようにする。アプリ側(読むだけの MCP サーバー `raceday/mcp/`、Chart の `mcp` 部分 0.2.0)は keiba-race-agent の change `raceday-mcp` で作る。こちらは公開の入口(DNS・Cloudflare Access・Ingress)と本番の values を持つ。12/27 の本番には影響を与えない(12/28 以降に入れる)。

## What Changes

- `terraform/cloudflare/raceday_mcp.tf` — `mcp.i-tk.dev` の A レコード(proxied、他の Web サービスと同じく ingress-nginx へ)と、Access のアプリケーション(`self_hosted` + Managed OAuth、DCR の戻り先は claude.ai / claude.com だけ、`grant` のアクセストークン 15m・グラントのセッション 336h)。出力 `raceday_mcp_access`(AUD タグ)
- `terraform/cloudflare/providers.tf`・`variables.tf`・`env.op` — Zero Trust 用の API トークンの provider alias `cloudflare.zero_trust`(スパイクで追加したものを持ってくる)
- `manifests/ingress/raceday-mcp.yaml` と `kustomization.yaml` — `mcp.i-tk.dev` → Service `raceday-mcp`(namespace `raceday`)の Ingress(cert-manager の TLS)
- `manifests/raceday/values.yaml`・`kustomization.yaml` — Chart を 0.2.0、runner のイメージを 0.2.0 に上げ、`mcp.*`(`enabled: true`・`image.tag`・`allowedHosts`・Access の team domain と AUD)を足す
- `docs/design/raceday.md` — MCP サーバーの節を追記
- スパイクのリソース(`raceday-mcp-spike` のトンネル・DNS・Access アプリケーション)は、このブランチに含めないので、apply すると消える(keiba-race-agent のタスク 1.5)

## Capabilities

### New Capabilities

- `apps/raceday-mcp`: raceday の読むだけの MCP サーバーの公開。Cloudflare Access(Managed OAuth)の後ろの `mcp.i-tk.dev`、Ingress、本番の values、Terraform による DNS と Access のアプリケーションを含む。

### Modified Capabilities

(なし。`apps/raceday` の CronJob の振る舞いは変わらない。Chart と runner の版だけが上がる)

## Impact

- **公開の入口**: `https://mcp.i-tk.dev/mcp`(Cloudflare Access のログインが必要。オリジンも `Cf-Access-Jwt-Assertion` を検証する)
- **Cloudflare**: DNS レコード 1つ、Access のアプリケーション 1つ(Terraform)。既存の再利用可能なポリシー `Emails` を使う
- **GHCR**: Chart `oci://ghcr.io/itk13201/raceday` 0.2.0、イメージ `raceday-runner:0.2.0`・`raceday-mcp:0.1.0`(keiba-race-agent 側で公開)
- **秘密情報**: 増えない(MCP の Pod には Secret を渡さない。AUD タグは秘密ではない)
- **master への push・terraform apply**: 利用者の確認を得てから。12/27 の本番が終わるまでは行わない
