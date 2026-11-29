import subprocess
import json

issues = [
    {
        "number": 33,
        "title": "Improve service imports to reduce duplication",
        "description": """## Status

**Ready** - The issue has been prepared for implementation.

## Summary

Currently, services are duplicated across multiple modules in `hosts.nix`, `modules/`, and various input flake modules (agenix, home-manager, etc.). This creates maintenance overhead and potential inconsistencies.

## Acceptance Criteria

- [ ] Create a service imports module at `modules/services.nix`
- [ ] Move all service definitions to this central location
- [ ] Update all hosts to use the centralized service imports
- [ ] Verify that all services are defined exactly once

## Current State

Services currently exist in:
- `hosts.nix` - Some basic services
- `modules/` - Various module files  
- Input flake modules (agenix, home-manager, etc.) - Their own service definitions

## Expected Outcome

A single source of truth for all service imports that can be easily modified and tested.

### References

- Related: #34 (Service isolation), #35 (Documentation)
""",
    },
    {
        "number": 34,
        "title": "Service isolation via parameterization",
        "description": """## Status

**Ready** - The issue has been prepared for implementation.

## Summary

Services should be parameterized so that they can be enabled/disabled/modified per host without requiring code changes to the service definitions themselves.

## Acceptance Criteria

- [ ] Create a parameterization framework for services
- [ ] Services should accept configuration parameters (enable/disable, options)
- [ ] Hosts should use simple boolean/function calls to enable services
- [ ] Service defaults should be documented in a README

## Benefits

- Easier to add/remove services without code changes
- Better separation of concerns
- More consistent across hosts

### References

- Related: #33 (Service imports)
""",
    },
    {
        "number": 35,
        "title": "Fix documentation drift between flake.nix and README.md",
        "description": """## Status

**Ready** - The issue has been prepared for implementation.

## Summary

The `flake.nix` file (auto-generated) contains input definitions that are not reflected in the `README.md` or other documentation, creating confusion about what's actually configured.

## Acceptance Criteria

- [ ] Document all flake inputs in README.md
- [ ] Add a section explaining how to modify the flake
- [ ] Create/update CONTRIBUTING.md with guidelines for maintaining docs
- [ ] Consider auto-generating documentation from flake.nix

### References

- Related: #33 (Service imports), #34 (Service isolation)
""",
    },
    {
        "number": 36,
        "title": "Derive CI matrix from hosts.nix automatically",
        "description": """## Status

**Ready** - The issue has been prepared for implementation.

## Summary

Currently, the GitHub Actions CI matrix is hardcoded and doesn't reflect changes to `hosts.nix`. If a host is added/removed, the CI needs manual updates.

## Acceptance Criteria

- [ ] Create a script or Nix expression that extracts hosts from `hosts.nix`
- [ ] Automatically generate CI matrix based on available hosts
- [ ] Document how to add new hosts to the CI
- [ ] Add tests for host enumeration

### References

- Related: #35 (Documentation)
""",
    },
    {
        "number": 38,
        "title": "Fix Nix flake evaluation stack overflow error",
        "description": """## Status

**Ready** - The issue has been prepared for implementation.

## Summary

`nix flake check` fails with a stack overflow error during nixpkgs evaluation:

```
error: stack overflow; max-call-depth exceeded
at «github:nixos/nixpkgs/...»/lib/trivial.nix:1011:7
```

This appears to be caused by circular dependencies in the flake inputs or infinite recursion during module evaluation.

## Acceptance Criteria

- [ ] Identify exact source of circular dependency or infinite loop
- [ ] Fix by restructuring flake inputs or removing circular follows chains
- [ ] Verify that `nix flake check` passes after fix
- [ ] Document any nixpkgs version constraints needed

### Current Attempts

Multiple attempts have been made to resolve this:
1. Adding explicit `flake-compat` definition
2. Using older nixpkgs versions (24.05, 23.11)
3. Fixing circular dependencies between agenix-rekey and comin

The issue persists despite these attempts, suggesting a deeper problem with the flake structure itself.

### References

- Related: #37 (CI issues due to flake check failure)
""",
    },
]

print(json.dumps(issues, indent=2))
