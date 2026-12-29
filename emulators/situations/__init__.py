"""All situations, in the order in which "all" goes through them: from harmless to severe."""
from . import alarms, data, network, release, security, services

ALL = {situation.name: situation for module in (alarms, services, release, security, data, network) for situation in module.SITUATIONS}
