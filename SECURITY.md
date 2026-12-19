# Security Policy

## Supported versions

Sweet has no released stable version. This repository does not currently publish a supported-version schedule or promise security fixes for a particular branch. Consumers should track the repository's current release information and review changes before upgrading.

## Reporting a vulnerability

Do not post suspected vulnerabilities in public issues. Use GitHub's private vulnerability reporting feature if it is enabled for this repository. If it is unavailable, contact the repository maintainers through a private channel listed in the repository profile. Do not include secrets or personal data in a report.

Include the affected revision or component, impact, reproduction steps, and any safe proof of concept. Allow maintainers time to investigate and coordinate disclosure before publishing details. No response or remediation deadline is currently promised.

## Security model and guidance

For a new boundary, use the [threat model template](sweet/.specify/README.md#threat-model-template) in its owning specification.

Sweet is a systems framework. Applications remain responsible for deployment configuration, authentication and authorization policy, TLS termination, secret storage, and resource budgets. Treat network input, plugin or middleware code, configuration, and serialized data as untrusted.

For deployments, keep dependencies and the compiler toolchain aligned with the repository's documented environment; validate and bound inputs at trust boundaries; enforce request, connection, and concurrency limits appropriate to the service; configure TLS and authentication explicitly; avoid logging secrets; and review parser, allocator, and asynchronous buffer-lifetime changes carefully. Do not rely on a feature being present merely because a design document describes it: verify the implementation and deployment configuration in use.
