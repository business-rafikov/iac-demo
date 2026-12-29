# Which cell serves which country, as two-letter codes (ISO 3166). Countries that are in no list
# go to default_cell. This decides only where visitors are sent, not where goods are sold.
cells = {
  eu = {
    account = "production-eu"
    countries = [
      # European Union
      "AT", "BE", "BG", "HR", "CY", "CZ", "DK", "EE", "FI", "FR", "DE", "GR", "HU", "IE",
      "IT", "LV", "LT", "LU", "MT", "NL", "PL", "PT", "RO", "SK", "SI", "ES", "SE",
      # United Kingdom with Gibraltar, Guernsey, Jersey, Isle of Man
      "GB", "GI", "GG", "JE", "IM",
      # Iceland, Liechtenstein, Norway, Switzerland; Aland, Faroe Islands, Svalbard
      "IS", "LI", "NO", "CH", "AX", "FO", "SJ",
      # Andorra, Monaco, San Marino, Vatican
      "AD", "MC", "SM", "VA",
      # Albania, Bosnia and Herzegovina, Kosovo, Montenegro, North Macedonia, Serbia
      "AL", "BA", "XK", "ME", "MK", "RS",
      # Moldova, Ukraine, Turkey, Georgia, Armenia
      "MD", "UA", "TR", "GE", "AM",
    ]
  }
  us          = { account = "production-us", countries = ["US", "CA"] }
  au          = { account = "production-au", countries = ["AU", "NZ"] }
  development = { account = "development", countries = [] }
  testing     = { account = "testing", countries = [] }
}
default_cell  = "eu"
catalog_owner = "eu"

# Cell with the reporting database of the central office, if it is open; otherwise the first open one.
reports_cell = "eu"

# Private addresses at which the CRM of a location answers questions of the other locations:
# output customer_api_address of each production cell, entered after its first deployment.
# Without an entry the others do not connect to it: claude/common-data.md.
#   customer_api_addresses = { eu = "com.amazonaws.vpce.eu-west-1.vpce-svc-0123456789abcdef0" }
customer_api_addresses = {}
