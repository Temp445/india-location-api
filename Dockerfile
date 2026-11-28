FROM node:22-alpine
WORKDIR /app
RUN apk add --no-cache curl
COPY package.json ./
RUN npm install --omit=dev
COPY server.js ./

# Download latest All-India SQLite DB directly from Hugging Face CDN
ENV HF_HOST="huggingface.co"
ENV HF_PATH="datasets/Nivi34/india-overture-maps/resolve/main/india_locations.db"
RUN curl -fL "https://${HF_HOST}/${HF_PATH}" -o india_locations.db

EXPOSE 3000
CMD ["npm", "start"]
