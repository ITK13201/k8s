## 1. 下書き(2026-12-26、push しない)

- [x] 1.1 ブランチ `add-raceday-mcp` を master から作り、スパイクのブランチから provider alias `cloudflare.zero_trust`(`providers.tf`・`variables.tf`・`env.op`)を持ってくる。確認: `git diff master --stat` にスパイクの `raceday_mcp_spike.tf` が無い
- [x] 1.2 `terraform/cloudflare/raceday_mcp.tf` を作る(A レコード、Access のアプリケーション `self_hosted` + Managed OAuth + `grant` 15m/336h、`allow_any_on_localhost = false`、出力 `raceday_mcp_access`)。確認: `terraform fmt -check` で新しいファイルに差分が無い
- [x] 1.3 `manifests/ingress/raceday-mcp.yaml` を作り `kustomization.yaml` に足す。確認: `kustomize build manifests/ingress/` に host `mcp.i-tk.dev` の Ingress がある
- [x] 1.4 `manifests/raceday/values.yaml` に `mcp.*` を足し、Chart と runner のイメージを 0.2.0 にする(`mcp.access.audience` は空のまま)。確認: keiba-race-agent の手元の Chart で `helm template -f manifests/raceday/values.yaml` が `mcp.access.audience is required` で失敗し、AUD に仮の値を入れると Deployment・Service が出る
- [x] 1.5 `docs/design/raceday.md` に MCP サーバーの節を足す

## 2. 公開を待つ(12/27 の本番の後)

- [x] 2.1 keiba-race-agent 側で Chart `raceday` 0.2.0・`raceday-runner:0.2.0`・`raceday-mcp:0.1.0` が公開され、ghcr のパッケージが公開になった後に、ログインしていない状態で確かめる。確認: `helm show chart oci://ghcr.io/itk13201/raceday --version 0.2.0` と `docker pull ghcr.io/itk13201/raceday-mcp:0.1.0` が成功する

## 3. Cloudflare(利用者の確認を得てから)

- [x] 3.1 `make tf-cloudflare-plan`(または `op run --env-file=terraform/cloudflare/env.op -- terraform -chdir=terraform/cloudflare plan`)。確認: 作成が2つ(`raceday_mcp` の DNS と Access のアプリケーション)、削除がスパイクの5つ(トンネル・トンネルの設定・DNS・Access のアプリケーション。トークンの data source は消えるだけ)で、他に変更が無い
- [ ] 3.2 利用者の確認を得てから apply する。確認: `terraform output raceday_mcp_access` に `aud` がある。手元の cloudflared のコンテナ `raceday-mcp-spike-tunnel` を止める
- [x] 3.3 `manifests/raceday/values.yaml` の `mcp.access.audience` に 3.2 の `aud` を入れる。確認: `kustomize build --enable-helm manifests/raceday/` が spec「本番の values で MCP サーバーを有効にすること」の kustomize build のシナリオを満たす

> 2026-12-27: 2.1 は Chart 0.2.0・`raceday-runner:0.2.0`・`raceday-mcp:0.1.0` をログインせずに取得できた。3.2 の apply で `raceday_mcp` の DNS と Access のアプリケーションができ、スパイクの DNS・Access のアプリケーション・トンネルの設定は消えた。スパイクのトンネル本体は cloudflared を止めた後も「active connections」で消せず残っている(DNS も設定も無いので害は無い。時間をおいて apply し直す)。AUD は `23e101bc…f576`。3.3 の kustomize build で、今の master との差は Chart の版のラベル・runner のイメージ 0.2.0・Deployment と Service の追加だけだった。

## 4. 配置(利用者の確認を得てから master に push)

- [ ] 4.1 利用者の確認を得てから master に push する。確認: `kubectl get application k8s-raceday k8s-ingress -n argocd` が Synced・Healthy、`kubectl get deploy raceday-mcp -n raceday` が 1/1、CronJob は変わらず動く(次の起動のログに `status/` の書き込みがある)
- [ ] 4.2 Cloudflare を通さないアクセスが拒否される。確認: spec の「Cloudflare を通さないアクセス」と「ログインしていないリクエスト」のシナリオ
- [ ] 4.3 claude.ai のカスタムコネクタに `https://mcp.i-tk.dev/mcp` を登録し、スマホから「今日の当日処理の状態は?」に答える。確認: keiba-race-agent のタスク 13 の確認
