# How Lilt measures activity

Lilt samples on a serial background queue every three seconds with the panel open. After the first pair of samples it skips alternate ticks while closed, for a six-second background interval. Charts place readings by their timestamps. The first sample establishes a baseline. A dash means the reading is unavailable. A zero means a measured interval had no activity.

The one-minute and five-minute views expand as samples arrive. A gap of at least 15 seconds or a backward clock adjustment starts a new history. Inspecting a point holds a copy of that window while new samples arrive. Closing the panel releases the held window. Quitting clears the history.

| Metric | Chart and stacked layers | Ranking |
| --- | --- | --- |
| CPU | Busy host ticks divided by total ticks. User includes nice time. System covers kernel time. | Process user and system time divided by elapsed time. 100% of one core appears as 1.00. |
| Memory | Non-purgeable anonymous pages, wired pages and physical compressor pages as shares of installed RAM. | Physical footprint in binary units. Shared pages and accounting rules prevent exact reconciliation. Usage alone does not measure memory pressure. |
| Disk | Bytes read and written per second. Changing between Processes and Devices changes the chart source. | Per-process disk counters or I/O Registry block driver counters. Device names include capacity. A mounted disk image can appear alongside its backing drive and both may count the same work. |
| Network | Received and sent bytes per second across active Ethernet-type en interfaces. Tunnel and loopback interfaces are excluded. | Processes uses external traffic summaries from macOS nettop. Interfaces lists adapter counters. |

**Why is the attributed network rate different?** The totals come from interfaces. Process rates compare two snapshots of sockets that macOS reports for readable processes. Short connections can disappear between samples. Some work belongs to a helper, VPN or protected process. The snapshots also have different timing. The attributed rate can be higher or lower than the interface total. Treat it as a diagnostic estimate.

The panel shows up to 20 rows in descending order. A process must have the same PID and start time for both readings. Counter resets, missing baselines and gaps suppress the affected rates. A newly attached drive needs two samples. Processes with zero disk or network activity drop out of the corresponding rankings. The process list can remain empty when the adapter or drive is active.

Lilt invokes `/usr/bin/nettop` in numeric process-summary mode. It requests only byte counts alongside process identifiers. Lilt keeps samples, names and PIDs in memory while saving display preferences locally. Launch at login uses macOS login items. Copy actions put the selected field on the system clipboard.
