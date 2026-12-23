# Getting Support for InkNotes

Thank you for using **InkNotes**! Because InkNotes is an open-source project maintained on a **volunteer basis** (with no paid support tier or guaranteed response SLA), following the channels below helps us triage issues efficiently.

## Where to Get Help

| Topic | Channel |
| :--- | :--- |
| **Bug reports** | Open a [**Bug Report**](https://github.com/paoloojs/inknotes/issues/new?template=bug_report.yml) on GitHub Issues |
| **Feature requests** | Check [ROADMAP.md](ROADMAP.md) and existing issues first, then open a [**Feature Request**](https://github.com/paoloojs/inknotes/issues/new?template=feature_request.yml) |
| **Hardware & stylus reports (`device_report`)** | Submit a [**Hardware & Stylus Report**](https://github.com/paoloojs/inknotes/issues/new?template=device_report.yml) to help validate real devices for [docs/DEVICE_MATRIX.md](docs/DEVICE_MATRIX.md) |
| **General questions & STEM workflows** | Use [**GitHub Discussions**](https://github.com/paoloojs/inknotes/discussions) |
| **Security vulnerabilities** | **Do not open a public issue** — report privately via [SECURITY.md](SECURITY.md) |

## Before Reporting a Bug

1. Search [existing issues](https://github.com/paoloojs/inknotes/issues) to see whether the issue is already tracked or fixed on `main`.
2. Export your local diagnostic logs from inside InkNotes:
   - Open **Settings → Diagnostics** and export the log file.
   - InkNotes stores diagnostic logs strictly locally, automatically redacts user-identifying local filesystem paths (`<redacted>`) on export, and never records sync passwords or OAuth tokens.
3. Attach the exported logs (along with your InkNotes version, OS/device, input hardware, and clear steps to reproduce) to your GitHub Issue. Avoid attaching notebooks or screenshots containing personal or sensitive data.

## Security Issues

If you discover a security vulnerability, please follow the private disclosure instructions in [SECURITY.md](SECURITY.md) instead of opening a public issue or discussion.
