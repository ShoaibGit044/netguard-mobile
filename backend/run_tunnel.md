# Reaching a PC from another network (Cloudflare Tunnel or ngrok)

Use this only when the phone and the PC are NOT on the same Wi-Fi. A tunnel makes the service
reachable from the internet, so keep `--auth firebase-admin` (or `google-auth`) ON and stop the tunnel when done.

## 1. Start the backend
    sudo python main.py --source scapy --iface wlan0 --service-account serviceAccountKey.json

## 2a. Cloudflare Tunnel (no account needed for a quick tunnel)
Install `cloudflared` (https://developers.cloudflare.com/cloudflare-one/connections/connect-networks/downloads/), then:

    cloudflared tunnel --url http://localhost:8765

It prints an address like `https://random-words.trycloudflare.com`. In the app: Remote PC, host =
`random-words.trycloudflare.com`, turn on "Use Secure Tunnel", leave the port empty. The app then uses
`wss://random-words.trycloudflare.com/ws`. A quick-tunnel address changes every time you start it.

## 2b. ngrok (account and auth token needed)
    ngrok http 8765
Use the `https://....ngrok-free.app` host in the app the same way.

## Notes
* WebSocket pings every 20 s keep the stream open through the tunnel.
* Same Wi-Fi instead? Use the PC's LAN address (`ws://192.168.x.x:8765/ws`) and no tunnel.
