# Scanner

Scanner runs on the iPhone or iPad, with no server or companion computer. It uses
Apple's Network framework and DNS-SD APIs. No Nmap code, scripts, or databases are
bundled or linked.

## Capabilities

| Capability | Implementation |
| --- | --- |
| TCP port checks | Complete a TCP connection and report accepted, explicitly refused, no reply, unreachable, or an error. |
| UDP port checks | Send a DNS query on 53, an NTP client query on 123, or an empty datagram on other ports. Only an actual datagram reply establishes an open result. |
| Port selection | Common TCP/UDP ports, web ports, 1–1024, all 1–65535, or comma-separated ports and ranges. |
| Timing | Gentle, Normal, and Fast control concurrency (4/16/32) and per-attempt timeouts (3/1.5/0.75 seconds). Up to two retries apply only to no-reply results. |
| Addressing | Hostnames, IPv4, IPv6, and scoped IPv6 addresses; selectable IP version. One resolved address is displayed and pinned for the scan. |
| Service information | Conventional port labels, passive server greetings including services on custom ports, and read-only HTTP HEAD requests on common HTTP ports. |
| Bonjour discovery | Browse 15 declared service types, retain live additions/removals, and resolve SRV/TXT records to a host and port. Selecting a service fills in a scan without starting it. |
| Output | Text, JSON, CSV, and NetUtils XML exports include completed checks from both complete and stopped scans. JSON preserves timing, timestamps, target, attempts, and completion status. XML is a NetUtils format, not the Nmap XML schema. |
| Cancellation | Stop connections, deadlines, retries, and scheduling when cancelled. Stop work when leaving Scanner or when the app enters the background. |

The scanner accepts one device on a connected, directly attached local network,
or loopback. It rejects multicast, IPv4 broadcast/network addresses, subnet input,
and names resolving outside those networks. It does not perform subnet sweeps.
Saved tab choices remain intact when upgrading; Scanner is also available in
Pages and can be added to the tab bar in Settings. Fresh installations show Host,
Connectivity, Ping, Scanner, and Pages, with Device accessible from Pages.

## Interpreting results

- **Open:** a TCP connection completed, or a UDP datagram arrived from the selected endpoint.
- **Refused:** the OS reported an explicit refusal. A host or intervening network device may be responsible.
- **No reply:** inconclusive. An unavailable host, packet loss, a firewall, or a service ignoring the request can produce silence. A UDP socket becoming ready or successfully sending data does not establish that the port is open.
- **Unreachable / Error:** preserve the networking failure rather than treating it as a closed port.
- **Permission needed:** stop the scan and provide a link to Settings when the networking stack reports a permission failure.

A conventional port label is not confirmed product/version detection. Response
text is displayed separately. UDP replies are shown as bounded hexadecimal data.

## Bonjour and permissions

`NSLocalNetworkUsageDescription` explains device scanning and Bonjour discovery.
Every browsed service type is listed in `NSBonjourServices`. The supported types
cover web, SSH/SFTP, SMB/AFP, screen sharing, printing, AirPlay/RAOP, Google Cast,
workstations, and device information. Discovery uses specific declared types;
arbitrary service-type enumeration and raw multicast/broadcast probes would need
additional entitlement consideration.

Bonjour lists advertised services, not every device on a network. Resolve timeouts
and services disappearing during resolution are reported without assuming the
device is offline. Discovery stops when leaving its screen; resolved details can
still be reviewed.

Local Network consent must be verified on a physical device: allow access, deny
access and open Settings, grant access and retry. Simulator tests cannot establish
the physical-device permission experience. A first scan can time out while the
permission alert is awaiting a response; retry after allowing access.

## Desktop Nmap features outside this implementation

There are no privileged SYN/ACK/FIN/raw-IP scans, packet-based OS fingerprinting,
MAC/ARP discovery, promiscuous packet capture, NSE scripts, vulnerability checks,
spoofing, or evasion modes. Full Nmap service/version fingerprint databases are not
included. Native TCP/UDP diagnostics and Bonjour provide the supported mobile
capabilities without claiming desktop Nmap parity.

## Verification

Scanner tests use local TCP/UDP listeners and a locally advertised Bonjour service.
They cover accepted/refused TCP connections, actual UDP replies and silent UDP
endpoints, bounded concurrency, retries, prompt cancellation, stale-result
suppression, address/port validation, privacy declarations, and export escaping.
UI coverage exercises the tab, scan controls, custom-port validation, TCP results,
full-range cancellation, Bonjour start/stop, and carrying a discovered service's
resolved host and port into the scan form without starting a scan.
