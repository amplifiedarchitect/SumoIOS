#!/bin/bash
# Runs the test browser that build.sh made, at the lowest priority.
cd "$(dirname "$0")/.." && exec nice -n 19 ./browser SumoAssistant/Page host/pages
