# True after a mail service is set up with its own SPF, DKIM and DMARC entries.
sends_mail = false

# Upper limit of the customer directory in each region: protection against loops and bills.
directory_limits = { reads_per_second = 1000, writes_per_second = 200 }
