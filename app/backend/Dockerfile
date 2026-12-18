FROM node:22-alpine AS deps
WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci --omit=dev
# Amazon DocumentDB requires TLS; the driver verifies against this CA bundle.
RUN wget -q -O /app/global-bundle.pem https://truststore.pki.rds.amazonaws.com/global/global-bundle.pem \
 && chmod 444 /app/global-bundle.pem

FROM node:22-alpine
ENV NODE_ENV=production
ARG GIT_SHA=dev
ENV APP_VERSION=$GIT_SHA
WORKDIR /app

COPY --from=deps /app/node_modules ./node_modules
COPY --from=deps /app/global-bundle.pem ./global-bundle.pem
COPY package.json server.js ./

USER 10001:10001
EXPOSE 3000

HEALTHCHECK --interval=30s --timeout=3s --start-period=10s \
  CMD node -e "fetch('http://127.0.0.1:3000/healthz').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))"

CMD ["node", "server.js"]
