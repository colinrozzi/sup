# sup

Supervisors: a small field for running Theater actors on our machines and showing what
they do. Each machine runs a field node and a supervisor actor; supervisors take signed
commands (start, stop, restart, status), spawn actors from manifests released on GitHub,
and relay their lifecycle and chain events back into the field.
