"""All experiments, in the order in which "all" goes through them: from harmless to severe."""
from . import alarms, data, network, release, security, services

ALL = {experiment.name: experiment for module in (alarms, services, release, security, data, network) for experiment in module.EXPERIMENTS}
