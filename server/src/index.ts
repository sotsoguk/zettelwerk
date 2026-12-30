import { buildServer } from './app.js';
import { loadConfig } from './config.js';

async function main() {
  const config = loadConfig();
  const server = await buildServer(config);

  const shutdown = async () => {
    await server.close();
    process.exit(0);
  };

  process.on('SIGINT', shutdown);
  process.on('SIGTERM', shutdown);

  await server.app.listen({ host: config.host, port: config.port });
  server.app.log.info(`Zettelwerk sync server listening on ${config.host}:${config.port}`);
}

main().catch((err) => {
  console.error('Failed to start Zettelwerk server:', err);
  process.exit(1);
});
