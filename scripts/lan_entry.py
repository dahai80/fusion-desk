"""Wi-Fi ingress for one paired controller. Never terminates Fusion Desk TLS."""
import argparse
import asyncio
import ipaddress


def private_v4(text):
    address = ipaddress.IPv4Address(text)
    if not any(address in ipaddress.ip_network(net) for net in
               ('10.0.0.0/8', '172.16.0.0/12', '192.168.0.0/16')):
        raise argparse.ArgumentTypeError('expected a private LAN address')
    return str(address)


async def pump(reader, writer):
    while data := await reader.read(65536):
        writer.write(data)
        await writer.drain()


async def serve(args):
    port = 18443
    allowed = {f'connect {name}:{port} http/1.{v}'.lower().encode()
               for name in (args.name, args.target) for v in (0, 1)}
    active = 0

    async def tunnel(reader, client):
        nonlocal active
        if client.get_extra_info('peername')[0] != args.phone or active >= 12:
            client.close()
            return
        active += 1
        host = None
        tasks = []
        try:
            request = await asyncio.wait_for(reader.readuntil(b'\r\n\r\n'), 3)
            if request.split(b'\r\n', 1)[0].lower() not in allowed:
                return
            upstream, host = await asyncio.wait_for(
                asyncio.open_connection(args.target, port), 2)
            client.write(b'HTTP/1.1 200 Connection Established\r\n\r\n')
            await client.drain()
            tasks = [asyncio.create_task(pump(reader, host)),
                     asyncio.create_task(pump(upstream, client))]
            await asyncio.wait(tasks, return_when=asyncio.FIRST_COMPLETED)
        except (OSError, asyncio.IncompleteReadError, asyncio.LimitOverrunError,
                asyncio.TimeoutError):
            pass
        finally:
            for task in tasks:
                task.cancel()
            client.close()
            if host:
                host.close()
            active -= 1
            await asyncio.gather(*tasks, return_exceptions=True)

    async with await asyncio.start_server(tunnel, args.bind, port, limit=8192) as server:
        await server.serve_forever()


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--bind', type=private_v4, required=True)
    parser.add_argument('--phone', type=private_v4, required=True)
    parser.add_argument('--name', required=True)
    parser.add_argument('--target', type=ipaddress.IPv4Address, required=True)
    opts = parser.parse_args()
    if opts.target not in ipaddress.ip_network('100.64.0.0/10'):
        parser.error('the target must be this Mac’s Tailscale address')
    opts.target = str(opts.target)
    asyncio.run(serve(opts))
