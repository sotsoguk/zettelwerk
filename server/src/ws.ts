export interface SyncSocket {
  readyState: number;
  send(data: string): void;
  close(code?: number, reason?: string): void;
  on(event: string, listener: (...args: unknown[]) => void): void;
}

interface ClientEntry {
  socket: SyncSocket;
  userId: string;
}

export class SyncHub {
  private clients = new Set<ClientEntry>();

  register(socket: SyncSocket, userId: string): void {
    const entry: ClientEntry = { socket, userId };
    this.clients.add(entry);
    socket.on('close', () => {
      this.clients.delete(entry);
    });
    socket.on('error', () => {
      this.clients.delete(entry);
    });
  }

  notifyUsers(userIds: Iterable<string>, seq: number): void {
    const targetSet = new Set(userIds);
    const payload = JSON.stringify({ type: 'sync_needed', seq });
    for (const client of this.clients) {
      if (targetSet.has(client.userId) && client.socket.readyState === 1) {
        try {
          client.socket.send(payload);
        } catch {
          this.clients.delete(client);
        }
      }
    }
  }

  closeAll(): void {
    for (const client of this.clients) {
      try {
        client.socket.close();
      } catch {
        // ignore
      }
    }
    this.clients.clear();
  }
}
