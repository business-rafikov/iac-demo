# Task

Describe the AWS infrastructure of a global ecommerce system as code (Terraform), following Infrastructure-as-Code principles.

Documentation index: `README.md`. Detailed documents: `claude/`. Decisions already made: `claude/decisions.md`.

# Business description

- Global ecommerce website.
- Suppliers are based in East Asia and Sub-Saharan Africa.
- The development team is based in Dubai (UAE) and Bengaluru (India).
- Sales primarily target Australia, New Zealand, the UK, the EU, the US and Canada.
- The L2 support team is based in the Philippines and Brazil.

# General technical description

A cloud-based ecommerce system with several components:

- **Website:** legacy WordPress site. Its customizations fetch the product catalog and reports from the CRM and send it authentication flows, customer behavior, orders and reviews. Payment gateway integrations inside WordPress accept payment data from customers and submit it to the gateways. The catalog contains many images and videos.
- **CRM:** the backend system, implemented with Laravel, Vue and MariaDB. It has bidirectional integrations with several banking APIs. Its scheduler runs from several thousand to tens of thousands of jobs per day, separately from the servers that answer requests.
- **Mobile app** for end users, distributed through Google Play and the App Store. It uses the backend REST APIs.
- **Backend API service** for the mobile app, implemented in Go. It accepts requests from the app and calls the CRM REST APIs.
- **RAG and AI agent service**, implemented in Python. It accepts requests from the mobile app and WordPress through the CRM and works with two AI models. It provides the L1 helpdesk and customer interaction workflows based on customer behavior. RAG may access CRM databases directly as well as through CRM APIs.
- **Evaluation service** for AI systems. It determines which of the two AI models gives better helpdesk answers and customer workflows. It has its own database on a separate MariaDB server. The UI for reviewing results is a separate module inside the CRM, which accesses this database directly.
- **Logging service**, written in Go. It accepts requests from all infrastructure components and writes the data to a ClickHouse database.
- **Kafka** receives events from all infrastructure components.
- **Grafana** shows data from ClickHouse and Kafka to the development team. The data science team fetches the same data through connectors.

# General technical requirements

- **Availability:** 99.99% uptime.
- **Releases:** new features are released gradually to particular regions and countries.
- **Alerts** on every overuse of resources. Alerts go to e-mail and Telegram and always name their environment; only critical ones of production also go to the on-call service.
- **Monitoring** of all processes and workflows across the infrastructure.
- **CI/CD:** all repositories (infrastructure and applications) are hosted on GitHub, so CI/CD is based on GitHub Actions.
- **VPN** protects access to all UIs and servers. The only exceptions are customer-facing entries (website, mobile API, media) and webhooks for external services (payment gateways, banks).
- **Emergency access:** direct access to deployed elements of the infrastructure is possible in extreme cases; it is limited in time, personal, recorded and raises an alarm.
- **Chaos engineering:** experiments in `chaos/` inject faults into a real environment before production starts. They roll everything back and never run where customers are served.
- **Response times:** content is cached, and servers are placed close to customers.
- **Network:** DNS, IP addresses and firewalls are part of the configuration.
- **Common data of locations:** a reporting database in Ireland with totals only, and a customer directory that says in which location a customer is at home. CRMs ask each other over private connections; customer data is not copied.
- **Locations:** one command switches between three locations and one. Customer data does not move by itself.
- **Autoscaling** covers services and storage, always with an upper limit.
- **Containers:** Podman first. Images are built, tested and run locally with rootless Podman; own servers run containers with rootless Podman. Docker is used only where Podman cannot do the task, with the reason documented.

# Out of scope

- Only the infrastructure configuration is implemented here.
- The functionality of the components themselves is not implemented.

# Format of results

- Configuration files.
- Detailed documentation in the `claude/` folder, including interaction diagrams and separate documents on:
  - potential expenses (`claude/costs.md`);
  - access control for all infrastructure components (`claude/access-control.md`).
- `README.md` with graphic pictures of the interaction of components (SVG files in `claude/images/`, drawn by `scripts/diagrams.py`; no text charts), in this order:
  1. overview: a general description of the business and the whole system, in the style of this file;
  2. for business users, in plain language: benefits, costs, limits, open decisions;
  3. for technical staff: how it is built, index of the documentation, checks, setup instructions.

Additional requirements arrive in conversation. Add the main ones to this file, record details in the documentation, and keep this file clear and correct.

# Rules for working in this repository

- Commit and push directly to `main`; branches and pull requests are not used.
- Tools: Terraform (version in `.terraform-version`) and Python for checks. `make check` runs the same checks as CI and needs no AWS account.
- Scripts in `scripts/`: shell for starting other programs, Python for working with data (structured files, calculations, rules that need tests).
- `modules/` holds reusable parts, `stacks/` holds root modules (one state each per account), and `config/` holds all values. A difference between environments is a value, never a copy of code.
- Each value is entered once in `config/`, on the highest level where it is the same: `config/*.tfvars` for the whole system (one file per subject), `config/environments/production.tfvars` and `nonproduction.tfvars` for the kind of environment, `config/environments/<account>/` for one environment. The files are listed in `claude/architecture.md`.
- Code never contains names of a particular domain, account or GitHub repository, and no e-mail addresses. They are values, each entered once, and the committed ones are neutral examples.
- Budgets are written in units; currencies are only in `config/money.tfvars`.
- Never commit secrets, state files or plan files. Secret values are set in AWS Secrets Manager.
- Nothing becomes reachable from the internet without an entry in `claude/network-and-vpn.md`.
- A change of architecture, cost or access is reflected in `claude/` in the same commit.
