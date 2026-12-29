# The only place with currencies. All budgets are written in units:
#   amount for AWS = units * unit.amount * aws.rate
# Example with dirhams, 1 unit = 100 AED:
#   unit = { amount = 100, currency = "AED" }
#   aws  = { currency = "USD", rate = 0.2723 }
money = {
  # What one unit is worth in your own currency.
  unit = { amount = 1, currency = "USD" }

  # The currency in which AWS counts costs, and how much of it 1 of your own currency buys.
  aws = { currency = "USD", rate = 1 }
}
