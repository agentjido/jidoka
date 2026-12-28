# Security Policy

## Supported Versions

| Release line | Source | Security fixes |
| --- | --- | --- |
| 1.0, unreleased | `main` in this repository | Yes, once 1.0 is released |
| 0.9.x, such as `0.9.0` on Hex | [jidoka-legacy](https://github.com/agentjido/jidoka-legacy) (archived) | No |
| Releases before 0.9 | None | No |

Jidoka 0.9.x receives no fixes, including security fixes. Its source
repository is archived, and new work goes into Jidoka 1.0, which replaces the
0.x API. Jidoka 1.0 will be the supported release line.

Published security advisories identify the affected versions and the version
that contains the fix. See the list of
[published security advisories](https://github.com/agentjido/jidoka/security/advisories).

## Report a Vulnerability

Report a suspected vulnerability with
[GitHub private vulnerability reporting](https://github.com/agentjido/jidoka/security/advisories/new).
You can report a vulnerability in 0.9.x, for example when it may also affect
1.0, but 0.9.x won't get a fix release.

Do not report a vulnerability in a public issue, discussion, or pull request.

Include this information when possible:

- A clear description of the vulnerability
- The affected versions
- Reproduction steps or a proof of concept
- The affected files or functions
- The possible confidentiality, integrity, or availability impact
- Known workarounds or a proposed fix
- Whether you shared the information with another party
- Whether you want public credit

Do not include real API keys, access tokens, private prompts, or user data.

## What to Expect

We aim to acknowledge a report within two business days. We will assess its
scope and severity, keep the reporter informed of important changes, and
develop and test a fix in private.

We use coordinated vulnerability disclosure. We will agree on a public
disclosure date with the reporter and other coordinators. The date can depend
on severity, active exploitation, fix complexity, and downstream risk.

For vulnerabilities in the Hex package, we can coordinate CVE assignment and
publication with the Erlang Ecosystem Foundation CVE Numbering Authority.

We will give public credit when the reporter requests it.

## Research Guidelines

Make a good-faith effort to:

- Avoid privacy violations
- Avoid service disruption or data destruction
- Access only the data that is necessary to demonstrate the vulnerability
- Keep vulnerability details private during the coordinated disclosure

We will not start legal action for good-faith security research that follows
this policy.

This project does not operate a bug bounty program or promise payment for
reports.
