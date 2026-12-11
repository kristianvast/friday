FROM oven/bun:1.4.4
WORKDIR /app
COPY package.json bun.lock ./
RUN bun install --frozen-lockfile --production --ignore-scripts
COPY index.ts imessage.ts agentsRelay.ts tee.ts push.ts preview.ts quota.ts billing.ts signin.ts email.ts cloud.ts provider.ts Doto-latin.woff2 Doto-OFL.txt ./
ENV NODE_ENV=production
LABEL "tee.launch_policy.allow_env_override"="GATEWAY_HOST,FIREBASE_PROJECT_ID,FIRESTORE_PROJECT_ID,FIREBASE_AUTH_DOMAIN,OWNER_EMAILS,DAILY_BUDGET_USD,APNS_KEY_ID,APNS_TEAM_ID,APNS_BUNDLE_ID,ACME_EMAIL"
LABEL "tee.launch_policy.log_redirect"="always"
EXPOSE 80 443
CMD ["bun", "index.ts"]
