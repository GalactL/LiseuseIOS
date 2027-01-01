import { loadConfig } from "./config.js";
import { createSyncServer } from "./server.js";

async function main(): Promise<void> {
  const config = loadConfig(process.env);
  const handle = createSyncServer(config);
  const address = await handle.listen();

  // Never log access tokens or any user/blob content.
  console.log(
    JSON.stringify({
      event: "server_started",
      host: address.host,
      port: address.port,
      protocolVersion: 1
    })
  );

  let shuttingDown = false;
  const shutdown = (signal: string) => {
    if (shuttingDown) {
      return;
    }
    shuttingDown = true;
    console.log(JSON.stringify({ event: "server_stopping", signal }));
    void handle
      .close()
      .then(() => {
        console.log(JSON.stringify({ event: "server_stopped" }));
        process.exit(0);
      })
      .catch(() => {
        process.exit(1);
      });
  };

  process.on("SIGINT", () => shutdown("SIGINT"));
  process.on("SIGTERM", () => shutdown("SIGTERM"));
}

void main().catch((err: unknown) => {
  const message = err instanceof Error ? err.message : String(err);
  console.error(JSON.stringify({ event: "startup_failed", message }));
  process.exit(1);
});
