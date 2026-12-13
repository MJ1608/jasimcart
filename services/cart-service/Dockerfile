FROM node:22-alpine AS deps
WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci --omit=dev

FROM node:22-alpine
ENV NODE_ENV=production
WORKDIR /app
COPY --from=deps /app/node_modules ./node_modules
COPY package.json ./
COPY src ./src
# The node image ships a non-root "node" user (uid 1000); pods run as 10001 anyway
USER 10001
EXPOSE 8080
CMD ["node", "src/index.js"]
