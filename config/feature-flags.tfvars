# New features by environment and country. An environment that is not listed does not have the
# feature. No countries means all countries of the environment. claude/ci-cd.md.
feature_flags = {
  new-checkout = {
    description = "Example: new checkout, first in one country"
    owner       = "ecom-team"
    remove_by   = "2027-06-30"
    environments = {
      development = { percent = 100 }
      testing     = { percent = 100 }
      # production-au = { percent = 10, countries = ["NZ"] }
    }
  }
}
