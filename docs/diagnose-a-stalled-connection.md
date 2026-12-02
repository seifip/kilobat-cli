# Find out why a Mac connection hangs

A request stalls while your Mac says Wi-Fi is connected. Check two things at the same time: which apps are moving data, and where the request stops. You can do both with the free Kilobat CLI.

## Watch what’s using the connection

In one terminal, start the live per-app view.

```sh
kilobat status --watch
```

Leave it running while you reproduce the stall. Look for a transfer that starts or grows at the same time. A large background upload is a useful clue on a hotspot or slow uplink. Stop the live view with Ctrl+C.

## Check the host from the same Mac

In a second terminal, run the connection diagnosis. This example uses a public host.

```sh
kilobat why example.com
```

Substitute the hostname you’re trying to reach. The result shows the steps Kilobat checked and where a step failed. Start with the hostname when you want to avoid repeating a request to a private path. Passing a full URL sends a request to that URL, including its query.

| What you see | What to try next |
| --- | --- |
| The host can’t resolve | Check DNS on this network. If you can, repeat the check on a known working connection. |
| The host responds, and one app starts a large upload as the stall begins | Pause that transfer if safe. Repeat the original request and compare what happens. |
| The host responds, the live view is quiet, and only one app fails | Check the app’s proxy, VPN or network rules. A terminal check can take a different path from the app. |

Run the two checks again after one change. A single clean sample only describes the moment you took it.

## Use this on a hotspot

The [open-source CLI](../README.md#quick-start) works on its own. If you want to remember a data budget or apply app-level network controls each time you join a hotspot, [see Kilobat for Mac](https://kilobat.app/?ref=cli&utm_source=github&utm_medium=owned_web&utm_campaign=kilobat_dec_2026&utm_content=cli_status_walkthrough).
