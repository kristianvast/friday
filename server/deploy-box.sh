#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

BOX="${1:-}"
MODE="${2:-}"
DIGEST="${3:-}"
PROJECT="${PROJECT:-friday-voice-tvomt}"
REGION="${REGION:-europe-west1}"
ZONE="${ZONE:-europe-west1-b}"
OWNER_EMAILS="${OWNER_EMAILS:-kristian@agrointel.no;kristianvastveit@gmail.com}"
DIGESTS="../FridayChat/Sources/FridayChat/Released/$BOX.txt"
ENV=(FIREBASE_PROJECT_ID="$PROJECT" FIRESTORE_PROJECT_ID="$PROJECT" FIREBASE_AUTH_DOMAIN=friday.vastveit.dev OWNER_EMAILS="$OWNER_EMAILS")

case "$BOX" in
  gateway)
    VM=friday-gateway
    DOCKERFILE=Dockerfile
    ENV+=(GATEWAY_HOST=gateway.friday.vastveit.dev DAILY_BUDGET_USD="${DAILY_BUDGET_USD:-3}"
      APNS_KEY_ID="${APNS_KEY_ID:-9X7FH892H8}" APNS_TEAM_ID="${APNS_TEAM_ID:-CVJWS3US42}" APNS_BUNDLE_ID="${APNS_BUNDLE_ID:-com.kristianvastveit.friday}")
    ;;
  context)
    VM=friday-context
    DOCKERFILE=Dockerfile.context
    ENV+=(CONTEXT_HOST=context.friday.vastveit.dev
      FIREBASE_API_KEY="$(gcloud secrets versions access latest --secret=friday-firebase-web-api-key --project="$PROJECT")")
    ;;
  *) echo "Usage: $0 gateway|context [--build-only | --sign-only | --digest sha256:...]" >&2; exit 64 ;;
esac
case "$MODE" in
  ""|--build-only|--sign-only) ;;
  --digest) [[ "$DIGEST" =~ ^sha256:[0-9a-f]{64}$ ]] && grep -qx "$DIGEST" "$DIGESTS" || { echo "--digest needs a digest listed in $DIGESTS" >&2; exit 64; } ;;
  *) echo "Unknown option $MODE" >&2; exit 64 ;;
esac
[[ -n "${ACME_EMAIL:-}" ]] && ENV+=(ACME_EMAIL="$ACME_EMAIL")

# Apps trust digests from their bundled list or from this list signed with the release key (served by release.sh at /sealed/).
sign_list() {
  local openssl key message
  openssl="$(for c in /opt/homebrew/opt/openssl@3/bin/openssl /usr/local/opt/openssl@3/bin/openssl openssl; do "$c" version 2>/dev/null | grep -q '^OpenSSL' && { echo "$c"; break; }; done)"
  [[ -n "$openssl" ]] || { echo "OpenSSL 3 is required to sign $DIGESTS" >&2; exit 1; }
  key="$(mktemp)"; message="$(mktemp)"
  chmod 600 "$key"
  local raw; raw="${FRIDAY_RELEASE_SIGNING_KEY:-$(security find-generic-password -s friday-release-ed25519 -w)}"
  case "$raw" in -----BEGIN*) printf '%s\n' "$raw" > "$key" ;; *) printf '%s' "$raw" | xxd -r -p > "$key" ;; esac
  printf 'friday-released:%s\n' "$BOX" | cat - "$DIGESTS" > "$message"
  "$openssl" pkeyutl -sign -inkey "$key" -rawin -in "$message" | base64 > "$DIGESTS.sig"
  base64 -d < "$DIGESTS.sig" > "$key"
  "$openssl" pkeyutl -verify -pubin -inkey ../rust/installer/release-key.pub.pem -rawin -in "$message" -sigfile "$key" >/dev/null
  rm -f "$key" "$message"
  echo "Signed $DIGESTS"
}
if [[ "$MODE" == --sign-only ]]; then sign_list; exit 0; fi

IMAGE="$REGION-docker.pkg.dev/$PROJECT/friday/$BOX"
if [[ "$MODE" != --digest ]]; then
  TAG="$IMAGE:$(git rev-parse --short HEAD)"
  CONFIG="$(mktemp)"
  SOURCE="$(mktemp -d)"
  trap 'rm -rf "$CONFIG" "$SOURCE"' EXIT
  git archive HEAD -- . | tar -x -C "$SOURCE"
  printf 'steps:\n- name: gcr.io/cloud-builders/docker\n  args: [build, -f, %s, -t, "%s", .]\nimages: ["%s"]\n' "$DOCKERFILE" "$TAG" "$TAG" > "$CONFIG"
  gcloud builds submit --project="$PROJECT" --region="$REGION" --config="$CONFIG" "$SOURCE"
  DIGEST="$(gcloud artifacts docker images describe "$TAG" --project="$PROJECT" --format='value(image_summary.digest)')"
  [[ "$DIGEST" =~ ^sha256:[0-9a-f]{64}$ ]] || { echo "No image digest for $TAG" >&2; exit 1; }
  echo "Image digest: $DIGEST"
  grep -qx "$DIGEST" "$DIGESTS" 2>/dev/null || echo "$DIGEST" >> "$DIGESTS"
  sign_list
fi
if [[ "$MODE" == --build-only ]]; then
  echo "Built $IMAGE@$DIGEST. Commit $DIGESTS, ship the apps, then run: $0 $BOX --digest $DIGEST"
  exit 0
fi

METADATA="^~^tee-image-reference=$IMAGE@$DIGEST~tee-restart-policy=Always~tee-container-log-redirect=true"
for PAIR in "${ENV[@]}"; do METADATA+="~tee-env-$PAIR"; done

if KEYS="$(gcloud compute instances describe "$VM" --project="$PROJECT" --zone="$ZONE" --format='value(metadata.items[].key)' 2>/dev/null)"; then
  KEEP="$(printf 'tee-env-%s\n' "${ENV[@]%%=*}")"
  STALE="$(printf '%s\n' "$KEYS" | tr ';' '\n' | grep '^tee-env-' | grep -vxF "$KEEP" | paste -sd, - || true)"
  [[ -n "$STALE" ]] && gcloud compute instances remove-metadata "$VM" --project="$PROJECT" --zone="$ZONE" --keys="$STALE"
  gcloud compute instances add-metadata "$VM" --project="$PROJECT" --zone="$ZONE" --metadata="$METADATA"
  gcloud compute instances reset "$VM" --project="$PROJECT" --zone="$ZONE"
else
  gcloud compute instances create "$VM" --project="$PROJECT" --zone="$ZONE" \
    --machine-type=n2d-standard-2 --confidential-compute-type=SEV --maintenance-policy=TERMINATE --shielded-secure-boot \
    --image-project=confidential-space-images --image-family=confidential-space \
    --service-account="$VM@$PROJECT.iam.gserviceaccount.com" --scopes=cloud-platform \
    --address="$VM" --tags="$VM" --metadata="$METADATA"
fi
echo "Deployed $IMAGE@$DIGEST to $VM. Commit $DIGESTS and ship the apps so they trust this build."
