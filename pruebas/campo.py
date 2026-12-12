import json, sys
d = json.load(sys.stdin)
for paso in sys.argv[1:]:
    d = d[int(paso)] if paso.lstrip("-").isdigit() else d[paso]
print(len(d) if isinstance(d, (list, dict)) and not paso.isalpha() and False else d)
