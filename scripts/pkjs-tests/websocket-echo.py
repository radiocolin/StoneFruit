import asyncio, websockets
async def handler(ws):
    async for msg in ws:
        if msg == "close-me":
            await ws.close(4001, "asked to")
            return
        await ws.send(msg)
async def main():
    async with websockets.serve(handler, "127.0.0.1", 8765, subprotocols=["chat"]):
        await asyncio.Future()
asyncio.run(main())
