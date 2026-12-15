# Connections · Multiplayer

A multiplayer version of the [NYT Connections](https://www.nytimes.com/games/connections) game, built with Phoenix LiveView.

![desktop gameplay screenshot](./readme-images/desktop.png)

## Controls

- Find groups of four cards connected by a common theme, then tap **Submit** to see if you've found a connection.
- **Tap** to select/deselect cards.
- **Long press** to deselect a card selected by somebody else (avoids accidental "double taps" when playing with multiple players).
- **Hint** will give a two-card hint on the first tap and then a three card hint on subsequent taps.

## Differences from NYT's game

- Mutiplayer: I often play Connections with family, and I disliked having to all huddle around a single screen, with only one person in control.
- Infinite guesses: I always disliked that the NYT game reveals all the categories after four failed guesses, as I found hard puzzles the most fun to play.
- No shuffle: I never found shuffling useful for this sort of puzzle, so I didn't bother to implement it.
- Hints: On really hard days were I was having no luck, I often wanted a bit of a hint to get me going, rather than literally just brute forcing until I got an "almost there" prompt.

## Joining a game

The home page lists the games being played right now, in the order they started, with each game's players. Click a game to join it, or **New Game** to start one. Anyone who opens the home page can see and join every game that has players online.

## Voice chat

**Join voice chat** on a game's page talks to everyone else in that game who has joined. Everyone on the game's page can see who has joined, whether or not the viewer has joined too: the avatars of players in voice chat carry a microphone badge, and a green ring goes around a player's avatar while the player speaks.

The server forwards the audio: each player's browser has a single WebRTC connection to the server, which receives the player's microphone and sends them everyone else's audio. Browsers only ever reach the server, so on networks that allow outgoing UDP they need no TURN server to get through their NATs. The server only takes WebRTC traffic over UDP, so players on networks that block UDP can't join voice chat. `ConnectionsMultiplayerWeb.VoiceChat.Peer` describes how it works.

On Fly.io, the WebRTC traffic is UDP, which needs a dedicated IPv4 address, because shared IPv4 addresses only carry HTTP and HTTPS. Each app needs its own:

```bash
fly ips allocate-v4 -a connections-multiplayer
fly ips allocate-v4 -a connections-multiplayer-staging
```

UDP to that address only reaches the machine on ports that `fly.toml` declares as UDP services, and each player in voice chat takes one of them. Both `fly.toml` files list ports 50000 to 50019, so up to 20 players, across every game on the machine, can be in voice chat at once. A player who joins while all 20 are taken keeps trying for about 15 seconds, then sees "Voice chat is full right now." To allow more, list more ports in the `[[services]]` block (a `start_port`/`end_port` range carries no UDP) and widen `VOICE_CHAT_UDP_PORTS` in `[env]` to match.

UDP to the dedicated address can reach any of an app's machines, not necessarily the one running the player's game, so voice chat only works while each app runs a single machine. The SQLite volume already keeps each app to one.

Browsers only allow the microphone on `localhost` or over HTTPS, so to try voice chat from a phone in development, use `https://<your computer's LAN address>:4001` (see below).

## Installing the app

The app is a progressive web app, so players can install it and run it in its own window:

- Chrome and Edge, on Android and desktop, offer to install it from the browser's menu or address bar.
- On iPhone and iPad, open the app in Safari, tap **Share**, then **Add to Home Screen**.

The installed app still needs an internet connection, because the game runs on the server. When it can't reach the server, or the server is down or restarting, it shows a "Can't connect" page, which reloads as soon as the server answers. The service worker, `priv/static/sw.js`, stores nothing: pages always come from the server, and static files rely on the browser's HTTP cache.

Voice chat works in the installed app as it does in a browser tab. iOS suspends home-screen apps in the background, though, so on iPhone and iPad voice chat stops while the app is in the background or the screen is locked. Game links also open in Safari there, rather than in the installed app, but players can open the installed app and join the game from the home page's list.

## Starting the server

  * Run `mix setup` to install and setup dependencies
  * Run `mix phx.gen.cert` to generate self-signed certificates for HTTPS in development, or remove the https configuration in `dev.exs`
  * Start Phoenix endpoint with `mix phx.server` or inside IEx with `iex -S mix phx.server`

Now you can visit [`localhost:4000`](http://localhost:4000) or [`https://localhost:4001`](https://localhost:4001) from your browser.
## Running the tests

  * Run `mix test` for the server's tests
  * Run `npm test --prefix assets` for the voice chat hook's and the service worker's tests, which need Node.js 22.12 or later
