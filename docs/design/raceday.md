# raceday デプロイ設計書

## 1. 概要

raceday は keiba-race-agent リポジトリの当日処理（race-day runner）。前日に `reports/` に push された評価 JSON を読み、JRA 公式から当日情報（馬場・取消・除外・馬体重・騎手変更）とオッズを取得して、期待値と購入額を計算し、Discord の Webhook に通知する。LLM は使わない。
常駐サービスではなく **CronJob**（既定 `*/2 7-17 * * *`、`Asia/Tokyo`）として動き、Ingress・Service は持たない。
Helm チャートを **OCI レジストリ `oci://ghcr.io/itk13201`**（chart 名 `raceday`、version `0.1.0`）から参照してデプロイする（calendarrabbit と同じ OCI 参照方式）。chart の `appVersion` とイメージ tag はどちらも `0.1.2`。

## 2. コンポーネント構成

| コンポーネント | 技術 | イメージ | 役割 |
|--------------|------|---------|------|
| initContainer `clone` | `raceday-clone`（git） | `ghcr.io/itk13201/raceday-runner:0.1.0` | keiba-race-agent を fine-grained PAT で HTTPS shallow clone し、結果を `/work/clone-status.json` に書く（失敗しても終了コード 0） |
| メインコンテナ | Python 3（標準ライブラリのみ） | 同上 | 1 回の起動で当日情報の取得・適用・オッズ・期待値・通知・記録を行う |

- イメージは public GHCR パッケージ（`imagePullSecrets` 不要）。image tag は `0.1.0` に固定する（`latest` は使わない）。
- 設定値は values の `raceday.config` をチャートが ConfigMap（`config.json`）に書き出してマウントする。本リポジトリの values では上書きせず、チャートの既定値を使う。
- Pod は `runAsNonRoot`・`readOnlyRootFilesystem`・`fsGroup` で動き、`concurrencyPolicy: Forbid`・`backoffLimit: 0` で同時実行と再試行をしない。

## 3. アーキテクチャ

```
CronJob raceday（2 分おき、7〜17 時 JST）
    └── Job → Pod
          ├── initContainer clone ── HTTPS ──→ github.com/ITK13201/keiba-race-agent（PAT）
          │       ↓ /work（emptyDir）
          └── main ── HTTPS ──→ www.jra.go.jp（当日情報・オッズ、5 秒間隔）
                  ├── HTTPS ──→ Discord Webhook（通知・エラー通知）
                  └── /data（PVC → PV: /mnt/hdd/data/k8s/pv/raceday/data）
```

外部への通信はアウトバウンドのみ。公開インターネットにも Tailnet にもサービスを露出しない。

## 4. ストレージ設計

| リソース | 容量 | ホストパス | storageClass | reclaimPolicy |
|---------|------|-----------|-------------|---------------|
| raceday データ PV（`raceday-data-pv`） | 1Gi | `/mnt/hdd/data/k8s/pv/raceday/data` | manual | Retain |

PVC には当日情報の累積（`day/`）・適用結果（`applied/`）・送信済みの印（`notified/`）・記録（`records/`）・アクセス時刻（`state/`）が日付ごとに入る。データ量は小さいため HDD に置く。
他アプリの unbound な `manual` PV と取り違えないよう、values の `persistence.volumeName: raceday-data-pv` で PV を名前で固定する。

## 5. シークレット設計

ESO + 1Password Connect で管理する。ExternalSecret は 1 つ。

| K8s Secret 名 | 1Password アイテム名 | キー |
|--------------|---------------------|------|
| `raceday-secret` | `raceday-secret`（vault `K8s-Secrets`） | GITHUB_TOKEN, DISCORD_WEBHOOK_URL, DISCORD_ERROR_WEBHOOK_URL |

- `GITHUB_TOKEN` は raceday 専用の fine-grained PAT（対象は keiba-race-agent のみ、Contents の Read-only のみ）。チャートは **initContainer にだけ** 渡し、メインコンテナには渡さない。
- `DISCORD_WEBHOOK_URL` は通常の通知先、`DISCORD_ERROR_WEBHOOK_URL` はエラー通知の通知先（別チャンネル）。
- values で `raceday.existingSecret: raceday-secret` を指定し、チャートに Secret を作らせない。
- PAT を更新するときは 1Password の値を変えるだけでよい（ESO が `refreshInterval: 1h` で Secret を更新し、次の起動で効く）。

## 6. マニフェスト構成

```
manifests/
├── namespaces/
│   └── raceday.yaml             # Namespace 追加
├── pv/
│   └── raceday-data.yaml        # データ PV（1Gi、HDD）
└── raceday/
    ├── kustomization.yaml       # helmCharts（OCI）+ resources
    ├── values.yaml              # Helm values
    └── external-secret.yaml     # ExternalSecret raceday-secret
```

### kustomization.yaml

```yaml
namespace: raceday
resources:
- external-secret.yaml
helmCharts:
- name: raceday
  repo: oci://ghcr.io/itk13201
  version: 0.1.0
  releaseName: raceday
  namespace: raceday
  valuesFile: values.yaml
  valuesMerge: override
```

### values.yaml

```yaml
fullnameOverride: raceday
image:
  repository: ghcr.io/itk13201/raceday-runner
  tag: "0.1.0"
suspend: true
persistence:
  enabled: true
  size: 1Gi
  storageClass: manual
  volumeName: raceday-data-pv
raceday:
  existingSecret: raceday-secret
```

`fullnameOverride: raceday` で CronJob・ConfigMap・PVC の名前を `raceday` に固定する（手動 Job の `--from=cronjob/raceday` で使う）。

## 7. 起動の切り替えと戻し方

| 操作 | 方法 | PC |
|------|------|----|
| 開催日に動かす | values の `suspend: false` を master に push | 要 |
| 開催のない日に止める | values の `suspend: true` を master に push | 要 |
| 当日の全体停止・券種の停止 | keiba-race-agent の `raceday/control.json` をスマホの GitHub アプリで編集（次の起動から効く） | 不要 |
| 1 回だけ手動で流す | `kubectl create job --from=cronjob/raceday raceday-manual-<n> -n raceday` | 要 |
| 版を戻す | `kustomization.yaml` の `version` と values の `image.tag` を前の版に戻して push | 要 |

## 8. Ansible PV ディレクトリ追加

`ansible/inventory/group_vars/workers/main.yml` の `server_setup_k8s_pv_dirs` HDD セクションに追加:

```yaml
- /mnt/hdd/data/k8s/pv/raceday/data
```

適用:

```bash
cd ansible/
ansible-playbook playbooks/workers.yml --tags k8s_pv_dirs
```

## 9. ArgoCD 管理

`manifests/argocd/application-set.yaml` の ApplicationSet が `manifests/*` を自動検出するため、追記は不要。`master` push 後に ArgoCD が `k8s-raceday` アプリを自動生成する。

## 10. バージョン管理

チャートとイメージは Renovate 対象外のため手動管理。リリースは keiba-race-agent でタグ `v*`（イメージ）・`raceday-v*`（チャート）を push して行う。更新時は kustomization.yaml の `version:` と values.yaml の `image.tag` を手動で更新する（raceday は chart の `appVersion` と `image.tag` をそろえる方針）。

## 11. 実装手順

1. **1Password に `raceday-secret` を登録**（GITHUB_TOKEN・DISCORD_WEBHOOK_URL・DISCORD_ERROR_WEBHOOK_URL）
2. **Ansible で PV ディレクトリ作成**（`ansible-playbook playbooks/workers.yml --tags k8s_pv_dirs`）
3. **レンダリング確認**: `kustomize build --enable-helm manifests/raceday/` で CronJob・ConfigMap・PVC・ExternalSecret が出て、Secret が出ず、CronJob が `suspend: true`・`timeZone: Asia/Tokyo` であること
4. **master push → ArgoCD 自動同期**
5. **動作確認**
   - `kubectl get secret raceday-secret -n raceday -o jsonpath='{.data}'` に 3 キーがある
   - `kubectl get pvc -n raceday` が `raceday-data-pv` に Bound
   - `kubectl get cronjob raceday -n raceday -o jsonpath='{.spec.suspend} {.spec.timeZone}'` が `true Asia/Tokyo`
   - 手動 Job を 1 回流し、clone の成功・終了コード 0・PVC への書き込み・Discord の起動通知を確認

## MCP サーバー(raceday-mcp)

change `add-raceday-mcp`(アプリ側は keiba-race-agent の change `raceday-mcp`)。当日処理の結果を、claude.ai のカスタムコネクタから読むだけの MCP サーバー。

```
claude.ai(スマホ) ── HTTPS ──→ Cloudflare Access(self_hosted + Managed OAuth)
    └── mcp.i-tk.dev(A レコード、proxied)→ ingress-nginx → Service raceday-mcp → Deployment raceday-mcp
                                                                    └── /data(runner と同じ PVC、readOnly)
```

- Chart `raceday` 0.2.0 の `mcp.enabled: true` で Deployment(replicas 1、`Recreate`)と Service が入る。Ingress は `manifests/ingress/raceday-mcp.yaml`。
- Pod には Secret を渡さない。`Cf-Access-Jwt-Assertion` を毎回検証する(issuer `https://i-tk.cloudflareaccess.com`、aud は Access のアプリケーションの AUD タグ)ので、Cloudflare を通らないリクエストは 401/403。
- runner はファイルをモード 0600 で書くので、MCP の Pod は runner と同じ uid(10001)で動く。
- DNS と Access のアプリケーションは `terraform/cloudflare/raceday_mcp.tf`。グラントのセッションは 2 週間(切れたら claude.ai で再ログイン)。

