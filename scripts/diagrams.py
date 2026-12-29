#!/usr/bin/env python3
"""Draws the pictures of README.md: claude/images/*.svg. After a change run: make diagrams

Every picture is a list of boxes and arrows with positions, nothing is downloaded.
diagrams.py --check only compares and fails if a picture is older than this file.
"""
import html
import pathlib
import sys

FOLDER = pathlib.Path(__file__).resolve().parent.parent / "claude" / "images"
# fill, border and icon
COLORS = {
    "people": ("#FFF4E0", "#E09B2D"), "outside": ("#F1F3F6", "#8792A2"), "edge": ("#E9E5FB", "#7A63D2"),
    "service": ("#E2EFFD", "#2F7FD1"), "crm": ("#DDF4EC", "#1F9A73"), "data": ("#FDE8EC", "#D0506B"), "ai": ("#FBE7F8", "#B650A8"),
}
LINE, TEXT, SOFT = "#53606F", "#1D2733", "#53606F"
# Icons in a square of 32, drawn with lines.
ICONS = {
    "person": '<circle cx="16" cy="10" r="6"/><path d="M4 29c0-8 5-11 12-11s12 3 12 11"/>',
    "browser": '<rect x="2" y="5" width="28" height="22" rx="3"/><path d="M2 12h28M6 8.6h.1M10 8.6h.1M14 8.6h.1"/>',
    "phone": '<rect x="8" y="2" width="16" height="28" rx="3"/><path d="M14 26h4"/>',
    "card": '<rect x="2" y="6" width="28" height="20" rx="3"/><path d="M2 12h28M7 20h7"/>',
    "bank": '<path d="M3 12 16 4l13 8zM6 12v12M13 12v12M19 12v12M26 12v12M3 27h26"/>',
    "shield": '<path d="M16 2 28 7v8c0 8-5 12-12 15C9 27 4 23 4 15V7z"/><path d="m10 16 4 4 8-8"/>',
    "lock": '<rect x="5" y="14" width="22" height="15" rx="3"/><path d="M10 14V9a6 6 0 0 1 12 0v5M16 20v4"/>',
    "cart": '<path d="M2 5h5l4 15h13l4-11H8.500"/><circle cx="13" cy="26" r="2.500"/><circle cx="23" cy="26" r="2.500"/>',
    "api": '<path d="m10 8-8 8 8 8M22 8l8 8-8 8M18 5l-4 22"/>',
    "gear": '<circle cx="16" cy="16" r="5"/><circle cx="16" cy="16" r="10"/><path d="M16 2v4M16 26v4M2 16h4M26 16h4M6 6l3 3M23 23l3 3M26 6l-3 3M9 23l-3 3"/>',
    "clock": '<circle cx="16" cy="16" r="13"/><path d="M16 8v8l6 4"/>',
    "database": '<ellipse cx="16" cy="7" rx="12" ry="4.500"/><path d="M4 7v18c0 2.500 5.400 4.500 12 4.500S28 27.500 28 25V7M4 16c0 2.500 5.400 4.500 12 4.500S28 18.500 28 16"/>',
    "bolt": '<path d="M18 2 6 18h9l-2 12 13-17h-9z"/>',
    "robot": '<rect x="5" y="10" width="22" height="17" rx="4"/><path d="M16 10V4M12 17v2M20 17v2M12 23h8M2 16v6M30 16v6"/><circle cx="16" cy="3.500" r="1.500"/>',
    "brain": '<circle cx="8" cy="8" r="4"/><circle cx="24" cy="8" r="4"/><circle cx="16" cy="18" r="4"/><circle cx="6" cy="26" r="3"/><circle cx="26" cy="26" r="3"/><path d="M12 8h8M10 11.500l3.500 3.500M22 11.500 18.500 15M8 24l4.500-3.500M24 24l-4.500-3.500"/>',
    "scale": '<path d="M16 3v26M8 29h16M5 8h22M5 8 1 18h8zM27 8l-4 10h8z"/>',
    "stream": '<path d="M2 8h20M2 16h26M2 24h20M19 4l5 4-5 4M25 12l5 4-5 4M19 20l5 4-5 4"/>',
    "list": '<rect x="4" y="3" width="24" height="26" rx="3"/><path d="M9 10h14M9 16h14M9 22h9"/>',
    "chart": '<path d="M3 3v26h26M8 22l6-8 5 4 8-11"/>',
    "bell": '<path d="M6 23c3-3 2-7 3-12a7 7 0 0 1 14 0c1 5 0 9 3 12zM13 27a3 3 0 0 0 6 0"/>',
    "globe": '<circle cx="16" cy="16" r="13"/><path d="M3 16h26M16 3c-9 8-9 18 0 26M16 3c9 8 9 18 0 26"/>',
    "pin": '<path d="M16 30C9 21 6 17 6 12a10 10 0 0 1 20 0c0 5-3 9-10 18z"/><circle cx="16" cy="12" r="4"/>',
    "box": '<path d="M16 2 29 9v14l-13 7L3 23V9zM3 9l13 7 13-7M16 16v14"/>',
}


class Picture:
    def __init__(self, name, width, height, title, description):
        self.name, self.width, self.height = name, width, height
        self.back, self.lines, self.front = [], [], []
        self.head = (title, description)
        self.text(width / 2, 40, title, 24, "bold")

    def text(self, x, y, content, size=14, weight="normal", color=TEXT, anchor="middle"):
        self.front.append(f'<text x="{x:g}" y="{y:g}" font-size="{size}" font-weight="{weight}" fill="{color}" text-anchor="{anchor}">{html.escape(content)}</text>')

    def icon(self, name, x, y, size, color):
        self.front.append(f'<g transform="translate({x:g} {y:g}) scale({size / 32:g})" fill="none" stroke="{color}" stroke-width="2.200" stroke-linecap="round" stroke-linejoin="round">{ICONS[name]}</g>')

    def area(self, x, y, w, h, title, color="#C4CCD6", fill="#FAFBFC"):
        self.back.append(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="16" fill="{fill}" stroke="{color}" stroke-width="1.500" stroke-dasharray="6 5"/>')
        self.text(x + 16, y + 25, title, 14, "bold", SOFT, "start")

    def box(self, x, y, w, h, kind, icon, title, *notes):
        """Low boxes have the icon on the left, high ones above the text."""
        fill, border = COLORS[kind]
        self.back.append(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="12" fill="{fill}" stroke="{border}" stroke-width="2"/>')
        rows = 18 * len(notes)
        if h > 130:
            top = y + (h - 48 - 28 - rows) / 2
            self.icon(icon, x + w / 2 - 22, top, 44, border)
            self.text(x + w / 2, top + 68, title, 17, "bold")
            for number, note in enumerate(notes):
                self.text(x + w / 2, top + 90 + 18 * number, note, 13, color=SOFT)
        else:
            self.icon(icon, x + 13, y + h / 2 - 16, 32, border)
            top = y + h / 2 + 5 - rows / 2
            self.text(x + 56, top, title, 15, "bold", anchor="start")
            for number, note in enumerate(notes):
                self.text(x + 56, top + 18 * (number + 1), note, 13, color=SOFT, anchor="start")

    def arrow(self, points, label="", at=None, both=False, dashed=False, color=LINE):
        way = " ".join(f"{x:g},{y:g}" for x, y in points)
        self.lines.append(f'<polyline points="{way}" fill="none" stroke="{color}" stroke-width="2.200" stroke-linejoin="round" marker-end="url(#end)"'
                          + (' marker-start="url(#start)"' if both else "") + (' stroke-dasharray="7 5"' if dashed else "") + "/>")
        if label:
            (x1, y1), (x2, y2) = points[0], points[-1]
            x, y = at or ((x1 + x2) / 2, (y1 + y2) / 2 - 8)
            for number, row in enumerate(label.split("\n")):
                self.front.append(f'<text x="{x:g}" y="{y + 16 * number:g}" font-size="13" fill="{TEXT}" text-anchor="middle" stroke="#FFFFFF" stroke-width="4" stroke-linejoin="round" paint-order="stroke">{html.escape(row)}</text>')

    def svg(self):
        marker = f'<path d="M0 0 10 5 0 10z" fill="{LINE}"/>'
        title, description = map(html.escape, self.head)
        parts = [
            f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {self.width} {self.height}" width="{self.width}" height="{self.height}" role="img" aria-labelledby="t d" font-family="Inter, \'Segoe UI\', Helvetica, Arial, sans-serif">',
            f'<title id="t">{title}</title><desc id="d">{description}</desc>',
            f'<defs><marker id="end" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto">{marker}</marker>'
            f'<marker id="start" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse">{marker}</marker></defs>',
            # A background of its own keeps the picture readable in the dark mode of GitHub.
            f'<rect width="{self.width}" height="{self.height}" rx="18" fill="#FFFFFF"/>',
            *self.back, *self.lines, *self.front, "</svg>"]
        return "\n".join(parts) + "\n"


def components():
    p = Picture("components", 1280, 930, "How the components work together",
                "Customers, payment gateways and banks reach the website, the mobile API and the CRM through a firewall and cache. "
                "Staff use a VPN. The CRM is the center and works with databases, the AI agent and the evaluation service. "
                "It also asks the customer directory and the CRM of other locations, and sends totals to the reporting database.")
    row = [80, 210, 340, 470, 600]
    p.area(232, 62, 1028, 690, "AWS, the same in each of the three locations")
    p.box(20, row[0] + 20, 180, 84, "people", "browser", "Customers", "in the browser")
    p.box(20, row[1] + 20, 180, 84, "outside", "card", "Payment", "gateways")
    p.box(20, row[2] + 20, 180, 84, "people", "phone", "Customers", "in the mobile app")
    p.box(20, row[3] + 20, 180, 84, "outside", "bank", "Banks")
    p.box(20, row[4] + 20, 180, 84, "people", "person", "Team and", "L2 support")
    p.box(290, row[0] + 20, 130, row[3] + 84 - row[0], "edge", "shield", "Protection", "Firewall, limits", "and cache", "(CloudFront)")
    p.box(290, row[4] + 20, 130, 84, "edge", "lock", "VPN")
    p.box(520, row[0] + 20, 190, row[1] + 84 - row[0], "service", "cart", "Website", "WordPress with its", "own MariaDB database")
    p.box(520, row[2] + 20, 190, 84, "service", "api", "Mobile API", "Go")
    p.box(800, row[0] + 20, 160, row[4] + 84 - row[0], "crm", "gear", "CRM", "Laravel and Vue", "", "Interface for apps", "Interface for staff", "Messages of banks", "Scheduler and jobs")
    p.box(1050, row[0] + 20, 195, 84, "data", "bolt", "Cache, queues", "Valkey")
    p.box(1050, row[1] + 20, 195, 84, "data", "database", "CRM database", "MariaDB")
    p.box(1050, row[2] + 20, 195, 84, "ai", "robot", "AI agent, RAG", "Python, L1 helpdesk")
    p.box(1050, row[3] + 20, 195, 84, "ai", "brain", "Two AI models", "Amazon Bedrock")
    p.box(1050, row[4] + 20, 195, 84, "ai", "scale", "Evaluation", "own MariaDB")
    p.area(232, 782, 1028, 130, "")
    p.text(248, 807, "Other locations and common data", 14, "bold", SOFT, "start")
    p.box(290, 816, 270, 78, "crm", "globe", "CRM of other locations", "customers at home there")
    p.box(620, 816, 280, 78, "data", "pin", "Customer directory", "number and home location")
    p.box(960, 816, 285, 78, "data", "chart", "Reporting database", "totals for the central office")
    p.arrow([(830, 704), (830, 768), (425, 768), (425, 816)], "asks and answers, private", (610, 762), both=True)
    p.arrow([(880, 704), (880, 816)], both=True)
    p.arrow([(930, 704), (930, 768), (1102, 768), (1102, 816)], "totals", (1020, 762))
    middle = [y + 62 for y in row]
    for number in range(4):
        p.arrow([(200, middle[number]), (290, middle[number])])
    p.arrow([(110, row[0] + 104), (110, row[1] + 20)], "card data", (152, row[1] - 1))
    p.arrow([(200, middle[4]), (290, middle[4])])
    p.arrow([(420, middle[0]), (520, middle[0])], "pages")
    p.arrow([(420, middle[1]), (520, middle[1])], "payments")
    p.arrow([(420, middle[2]), (520, middle[2])], "requests")
    p.arrow([(420, middle[3]), (800, middle[3])], "confirmations of banks")
    # Outgoing calls do not pass the protection for visitors.
    p.arrow([(800, 597), (110, 597), (110, row[3] + 104)], "calls to banking APIs", (610, 591))
    p.arrow([(420, middle[4]), (800, middle[4])], "work with orders, customers and evaluation results")
    p.arrow([(710, middle[0]), (800, middle[0])], "orders", both=False)
    p.arrow([(800, middle[1]), (710, middle[1])], "catalog")
    p.arrow([(710, middle[2]), (800, middle[2])], both=True)
    p.arrow([(960, middle[0]), (1050, middle[0])], "jobs", both=True)
    p.arrow([(960, middle[1]), (1050, middle[1])], "data", both=True)
    p.arrow([(960, middle[2]), (1050, middle[2])], "questions", both=True)
    p.arrow([(960, middle[4]), (1050, middle[4])], "results")
    p.arrow([(1147, row[2] + 20), (1147, row[1] + 104)], "reads", (1176, row[2] - 1))
    p.arrow([(1147, row[2] + 104), (1147, row[3] + 20)], "asks", (1172, row[3] - 1))
    p.arrow([(1147, row[4] + 20), (1147, row[3] + 104)], "compares", (1187, row[4] - 1))
    return p


def events():
    p = Picture("events", 1280, 600, "Events, records and alarms",
                "All components send events to Kafka, records to the logging service and measurements to monitoring. "
                "The logging service writes to ClickHouse, Grafana shows the data, alarms go to people.")
    p.area(20, 66, 220, 510, "All components")
    for number, (kind, icon, title) in enumerate((("service", "cart", "Website"), ("service", "api", "Mobile API"), ("crm", "gear", "CRM"),
                                                  ("ai", "robot", "AI agent"), ("ai", "scale", "Evaluation"))):
        p.box(40, 104 + 92 * number, 180, 74, kind, icon, title)
    p.box(350, 104, 190, 90, "data", "stream", "Kafka", "all events, 7 days")
    p.box(350, 280, 190, 90, "service", "list", "Logging", "service in Go")
    p.box(350, 456, 190, 90, "service", "chart", "Monitoring", "Prometheus and", "CloudWatch")
    p.box(670, 280, 190, 90, "data", "database", "ClickHouse", "records and events")
    p.box(670, 456, 190, 90, "edge", "bell", "Alarms", "with environment", "and level")
    p.box(1010, 104, 240, 90, "people", "brain", "Data science", "connectors, through VPN")
    p.box(1010, 280, 240, 90, "people", "chart", "Grafana", "for the team, through VPN")
    p.box(1010, 456, 240, 90, "people", "person", "People on duty", "e-mail, Telegram,", "on-call for critical ones")
    p.arrow([(240, 149), (350, 149)], "events")
    p.arrow([(240, 325), (350, 325)], "records")
    p.arrow([(240, 501), (350, 501)], "measurements")
    p.arrow([(445, 194), (445, 280)], "events", (478, 242))
    p.arrow([(540, 325), (670, 325)], "writes")
    p.arrow([(860, 325), (1010, 325)], "shows")
    p.arrow([(540, 149), (1010, 149)], "event streams")
    p.arrow([(765, 280), (765, 215), (1130, 215), (1130, 194)], "queries", (950, 209))
    p.arrow([(540, 501), (670, 501)], "limit exceeded")
    p.arrow([(860, 501), (1010, 501)], "messages")
    p.arrow([(445, 456), (445, 415), (1130, 415), (1130, 370)], "measurements, also those of Kafka", (790, 409))
    return p


def places():
    p = Picture("locations", 1280, 850, "Three locations close to customers",
                "A router sends every visitor to the location of the country: Ireland, Virginia or Sydney. "
                "Each location has all components and its own customer data. The CRMs can ask each other over private connections. "
                "Common are the customer directory, the catalog and the reporting database, none with names or addresses of customers.")
    p.box(400, 70, 480, 88, "edge", "globe", "Country router", "answers close to the visitor, knows no personal data")
    cells = ((30, "Ireland", "Europe, UK, all other countries"), (460, "Virginia", "US and Canada"), (890, "Sydney", "Australia and New Zealand"))
    for x, name, countries in cells:
        p.area(x, 232, 360, 292, "", "#7A94B0", "#F5F9FD")
        p.icon("pin", x + 16, 246, 32, "#7A63D2")
        p.text(x + 58, 260, name, 18, "bold", anchor="start")
        p.text(x + 58, 280, countries, 12.5, color=SOFT, anchor="start")
        p.box(x + 14, 300, 160, 62, "service", "cart", "Website")
        p.box(x + 186, 300, 160, 62, "service", "phone", "Mobile API")
        p.box(x + 14, 374, 160, 62, "ai", "robot", "AI services")
        p.box(x + 186, 374, 160, 62, "crm", "gear", "CRM")
        p.box(x + 14, 448, 160, 62, "data", "stream", "Kafka, logs")
        p.box(x + 186, 448, 160, 62, "data", "database", "Customers", "own database")
    p.arrow([(520, 158), (520, 195), (210, 195), (210, 232)])
    p.arrow([(640, 158), (640, 232)])
    p.arrow([(760, 158), (760, 195), (1070, 195), (1070, 232)])
    for x in (390, 820):
        p.arrow([(x, 405), (x + 70, 405)], both=True)
    p.arrow([(330, 524), (330, 552), (950, 552), (950, 524)], "private questions about single customers", (750, 546), both=True)
    p.area(30, 596, 1220, 234, "Common for all locations, without names or addresses of customers")
    for x in (120, 550, 1160):
        p.arrow([(x, 524), (x, 596)], both=True)
    p.box(50, 634, 380, 84, "data", "pin", "Customer directory", "number and home location, a copy everywhere")
    p.box(450, 634, 380, 84, "outside", "list", "Catalog", "products only, maintained in Ireland")
    p.box(850, 634, 380, 84, "data", "chart", "Reporting database", "in Ireland, only totals, for the central office")
    p.box(50, 732, 580, 84, "outside", "box", "Container images, public DNS", "the same tested versions everywhere")
    p.box(650, 732, 580, 84, "outside", "lock", "Backups and security records", "in separate, locked accounts")
    return p


def visitor():
    p = Picture("customer-request", 1280, 560, "A customer from Ireland opens the shop in Virginia",
                "The CRM in Virginia looks in its own database, then in the customer directory, then asks the CRM in Ireland "
                "over a private connection. Ireland checks the request, records it and returns only the necessary fields.")
    p.box(20, 200, 180, 90, "people", "person", "Customer", "at home in Ireland")
    p.area(270, 70, 520, 380, "Virginia", "#7A94B0", "#F5F9FD")
    p.area(960, 70, 300, 380, "Ireland", "#7A94B0", "#F5F9FD")
    p.box(300, 170, 190, 150, "crm", "gear", "CRM", "asks, never copies")
    p.box(580, 110, 190, 84, "data", "database", "Own database", "customers of the US")
    p.box(580, 300, 190, 84, "data", "pin", "Directory", "copy in Virginia")
    p.box(985, 200, 250, 90, "crm", "gear", "CRM", "for other locations, only reads")
    p.box(985, 345, 250, 84, "data", "database", "Customer database")
    p.arrow([(200, 245), (300, 245)], "1. login", (246, 237))
    p.arrow([(490, 190), (535, 190), (535, 152), (580, 152)], "2. not here", (534, 143))
    p.arrow([(490, 300), (535, 300), (535, 342), (580, 342)], "3. Ireland", (534, 362), both=True)
    p.arrow([(490, 245), (985, 245)], "4. private connection, signed request", (690, 237), both=True)
    p.arrow([(1110, 290), (1110, 345)], "5. reads, records", (1172, 322))
    p.text(640, 490, "6. The customer continues at the address of Ireland. Orders and changes are written only there.", 15, "bold")
    p.text(640, 518, "If Ireland does not answer, the shop says \"temporarily unavailable\", never \"unknown customer\".", 14, color=SOFT)
    return p


def main():
    FOLDER.mkdir(parents=True, exist_ok=True)
    old = []
    for picture in (components(), events(), places(), visitor()):
        file, content = FOLDER / f"{picture.name}.svg", picture.svg()
        if "--check" in sys.argv:
            if not file.exists() or file.read_text() != content:
                old.append(file.name)
        else:
            file.write_text(content)
            print(f"claude/images/{file.name}")
    if old:
        sys.exit(f"Older than scripts/diagrams.py: {', '.join(old)}. Run: make diagrams")
    if "--check" in sys.argv:
        print("Pictures are up to date")


if __name__ == "__main__":
    main()
