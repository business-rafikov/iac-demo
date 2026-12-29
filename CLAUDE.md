# Task: Implement AWS-style terraforming configuration in according to IaC principles.

# Business description

- Global ecommerce website.
- Suppliers are based in East Asia and Sub-Saharan Africa.
- Development team is based across Dubai, UAE and Bengaluru, India.
- Sales target primarily AU, NZ, UK, EU, US, Canada.
- L2 support team is based in the Philippines and Brazil.

# General technical description

Multicomponent cloud-based ecommerce system:

- Legacy website powered with Wordpress. Wordpress customizations fetch products catalog and reports from CRM in backend and submit authentication flow, customer behavior, orders, reviews to that CRM. Also, payment gateways integrations inside Wordpress accept payment data from customers and submit them to payment gateways. The catalog includes a lot of graphics and video.
- CRM system in backend is implemented with Laravel, Vue, and MariaDB. It contains bidirectional integration with a few banking APIs.
- Mobile app for end-users distributed via Google Play and App Store. It interacts with backend REST APIs.
- Backend API service for mobile app, implemented with Go. It accepts requests from mobile app and sends requests to CRM REST APIs.
- RAG and AI agent service implemented in Python. It accepts requests coming from mobile app and Wordpress via CRM and interacts with two AI models to provide for frontend L1 helpdesk service and customer interaction workflows basing on received information about customer behavior. RAG may access CRM databases as directly as via CRM APIs.
- Evaluation service for AI systems. It performs detection of what of two used AI systems is more performant in terms of quality of generated helpdesk and customer workflow logic. The service operates with its own database. UI for reviewing results of evaluation is implemented inside CRM as a separate module, it interacts with the database of evaluation service directly. The database is hosted on separate MariaDB server.
- Separate logging service written in Go that accepts requests from all components of infrastructure and writes data into Clickhouse database. 
- Kafka instance receives information about events from all components of infrastructure.
- Data from Clickhouse and Kafka are rendered in Graphana for development team and fetched by data science team through some connectors.

# General technical requirements

- 99.99% uptime.
- Gradual release of new features to particular regions/countries.
- Alerts on all overuse of resources.
- Monitoring of all processes and workflows across the infrastructure.
- CI/CD.

# Not required now

- Only infrastructure configuration in according to IaC principles should be implemented in configuration files.
- Implementation of all functionality of all components is not needed.

# Format of results

- Configuration.
- Detailed documentation in "/claude" folder (including interaction diagrams).
- README.md with general description of the project, setup instruction, and  index of documentation. Diagrams should be rendered inside README.md

Additional requirements will come in communication. That additional information may be partially saved in documentation. The current file must be improved and clarified if necessary. 
