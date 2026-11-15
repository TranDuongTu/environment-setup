# TCP / network debugging (macOS)

## Layers

- DNS → TCP → TLS → HTTP. Each inside the one below. Debug bottom-up.
- TCP handshake: SYN, SYN-ACK, ACK.

## DNS

```
dig +short github.com
dig +short localhost
```

## Check port reachable

```
nc -vz host 443
nc -vz -G 3 host 443
```

- `-G 3`: connect timeout, seconds (macOS).
- `Connection refused`: host replied RST; nothing listening. Instant.
- `Operation timed out`: no reply (drop, firewall, bad IP). Waits full timeout.

## Raw TCP server / client

```
nc -l 9000
nc -v localhost 9000
```

## Who listens / connections

```
lsof -nP -iTCP:9000
lsof -nP -iTCP:9000 -sTCP:LISTEN
lsof -nP -iTCP -sTCP:LISTEN
netstat -an -p tcp | grep 9000
```

- `-n`: no host lookup. `-P`: no port names.
- NAME: `local:port->remote:port (STATE)`. `*:9000 (LISTEN)` = all interfaces; `127.0.0.1:9000` = loopback only.
- A local connection shows twice (server side, client side).
- States: LISTEN, SYN_SENT (no answer), ESTABLISHED, TIME_WAIT, CLOSE_WAIT (app didn't close).
- "Address already in use": find PID with `-sTCP:LISTEN`, then `kill`.

## Packets

```
sudo tcpdump -i lo0 -n -S 'tcp port 9000'
sudo tcpdump -i en0 -n 'host 1.2.3.4 and tcp port 443'
```

- `lo0`: loopback. `en0`: usual Wi-Fi/Ethernet.
- Flags: `[S]` SYN, `[S.]` SYN-ACK, `[.]` ACK, `[P.]` data, `[F.]` FIN, `[R.]` RST.

## TLS / HTTP layer

```
openssl s_client -connect host:443 -servername host -brief </dev/null
curl -v https://host -o /dev/null
curl -sS -o /dev/null -w 'dns=%{time_namelookup} tcp=%{time_connect} tls=%{time_appconnect} total=%{time_total}\n' https://host
```

- Timing is cumulative: tcp includes dns, tls includes tcp.

## Error → layer

- `Could not resolve host`: DNS.
- `refused`: TCP, no listener.
- Timeout/hang: TCP, packets dropped.
- `unable to get local issuer certificate`, `hostname mismatch`: TLS cert validation.
- `wrong version number`: TLS to a plain port or plain to a TLS port.
- `certificate required`, `bad certificate`, `unknown ca`: TLS, mTLS client cert.

## Read tcpdump (relative seq)

```
sudo tcpdump -i lo0 -n 'tcp port 9000'
sudo tcpdump -i lo0 -n -S 'tcp port 9000'
```

- Use `127.0.0.1`, not `localhost` (may try `::1` first, extra noise).
- Line: `src.port > dst.port: Flags [..], seq a:b, ack N, win W, length L`.
- Each direction has its own random ISN. SYN lines show absolute seq; later lines relative. `-S` = absolute everywhere.
- `ack N` = all bytes before N received, send N next. Refers to the other side's stream.
- SYN and FIN each consume 1 seq number (`ack = seq + 1`).
- `seq 1:4` = bytes 1..3, `length 3`. `Hi` + Enter = 3 bytes (`\n`). Check: `printf 'Hi\n' | xxd`.
- `win`: receive window. Extra pure ACK with new `win` after the handshake = window update.
- `options mss/wscale/sackOK/TS`: negotiated in SYN packets.

## Handshake

```
C > S: [S]   seq X
S > C: [S.]  seq Y, ack X+1
C > S: [.]   ack Y+1
```

## Data

```
C > S: [P.] seq 1:4, ack 1, length 3
S > C: [.]   ack 4, length 0
```

- `[P.]` = PSH+ACK: deliver to app now.

## Graceful close (FIN)

```
C > S: [F.]  seq 4
S > C: [.]   ack 5
S > C: [F.]  seq 1
C > S: [.]   ack 2
```

- Each direction closes independently (half-close).
- Closer (first FIN) ends in TIME_WAIT (~30s on macOS).

```
netstat -an -p tcp | grep 9000
while true; do netstat -an -p tcp | grep 9000; echo ---; sleep 1; done
```

## RST (abort)

- Closed port: SYN → `[R.]`.
- `SO_LINGER` 0 on close:

```
python3 -c "
import socket, struct, time
s = socket.create_connection(('127.0.0.1', 9000))
s.send(b'Hi\n')
time.sleep(1)
s.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, struct.pack('ii', 1, 0))
s.close()
"
```

- Close with unread data in receive buffer (type into the server `nc` within 10s):

```
python3 -c "
import socket, time
s = socket.create_connection(('127.0.0.1', 9000))
time.sleep(10)
s.close()
"
```

- Peer sees `ECONNRESET`; no TIME_WAIT; pending data discarded.
- `kill -9` on nc still sends FIN, not RST.
