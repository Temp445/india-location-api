FROM node:22-alpine
WORKDIR /app
RUN apk add --no-cache curl
COPY package.json ./
RUN npm install --omit=dev
COPY server.js ./

# Download latest All-India SQLite DB directly from Hugging Face CDN
RUN curl -fL "https://huggingface.co" -o india_locations.db

EXPOSE 3000
CMD ["npm", "start"]
