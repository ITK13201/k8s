## Context

- アプリ側は keiba-race-agent の change `raceday-mcp`。Chart `raceday` 0.2.0 が `mcp.enabled` で Deployment(replicas 1、`Recreate`)と ClusterIP の Service `raceday-mcp`(port 名 `http`)を足す。PVC は runner と同じものを読み取り専用でマウントし、`podSecurityContext`(uid 10001)も同じ(runner はファイルをモード 0600 で書く)。Ingress は Chart に無い。
- 2026-12-26 のスパイク(このリポジトリのブランチ `raceday-mcp-spike`、`terraform/cloudflare/raceday_mcp_spike.tf`)で確かめたこと:
  - Access の種類 `mcp` では tools/call がオリジンに届かない。`self_hosted` + Managed OAuth なら届き、オリジンに `Cf-Access-Jwt-Assertion` が付く。
  - `grant` を指定しないとアクセストークンが 6 秒で切れ、リフレッシュトークンも出ない。15m / 336h で、54 分後も再ログインなしで使えた。
- 他の Web サービスは、自宅の IP への proxied の A レコード → ingress-nginx(cert-manager の TLS)。Access のアプリケーションは今まではダッシュボードで作っていた(再利用可能なポリシー `Emails`)。

## Goals / Non-Goals

**Goals:**
- `mcp.i-tk.dev` を Access の後ろで公開し、claude.ai のカスタムコネクタから使えるようにする。
- Cloudflare を通らないリクエスト(自宅の IP に直接・`kubectl port-forward`)は、オリジンの JWT の検証で 401/403 にする。

**Non-Goals:**
- Cloudflare Tunnel への移行(他のサービスと同じ A レコード + ingress-nginx を使う)。
- 既存の Access アプリケーション(ArgoCD など)の Terraform への取り込み。

## Decisions

### DNS は A レコード + ingress-nginx

`dns.tf` の `web_subdomains` と同じ形のレコードを `raceday_mcp.tf` に置く(Access のアプリケーションと一緒に読めるように1ファイルにまとめる)。スパイクのトンネルは手元の PC に届けるためのもので、本番では使わない。

### Access は `self_hosted` + Managed OAuth、`grant` を明示

スパイクの結果のとおり。DCR の戻り先は `https://claude.ai/api/mcp/auth_callback`・`https://claude.com/api/mcp/auth_callback` だけで、`allow_any_on_localhost` は false(スパイクの MCP Inspector 用の許可は持ってこない)。

### AUD タグは apply の後に values に入れる

AUD タグは Access のアプリケーションを作ると決まる。Chart は `mcp.access.audience` が空だと展開に失敗するので、`terraform apply` → 出力の `aud` を values に書く → push の順にする。

### 順番

オリジンの JWT の検証が入ったイメージより前に Ingress を作らない(keiba-race-agent の spec `raceday-mcp-deployment`)。Chart 0.2.0 と `raceday-mcp:0.1.0` の公開 → `terraform apply` → values に AUD → master に push(Deployment・Service・Ingress が同時に入る)。

## Risks / Trade-offs

- [Chart 0.2.0 で runner のイメージも 0.2.0 になる] → runner の変更は `status/`・`reports/` の書き込みの追加だけで、通知の内容は変わらない(keiba-race-agent のタスク 2 で compose の前後を比べて同じ)。12/27 の後に入れる。
- [RWO の PVC を CronJob の Pod と MCP の Pod が同時に掴む] → ノードが1つ(worker01 の local PV)なので、同じノードの複数の Pod から使える。
- [スパイクのリソースが残る] → このブランチの apply で消える。plan で destroy が5つ(トンネル・トンネルの設定・DNS・Access アプリケーション)あることを確かめる。
