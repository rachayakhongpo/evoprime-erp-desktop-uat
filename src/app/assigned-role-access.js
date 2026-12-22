import { menuGroups, menuRouteOperation, roleMenuAllows } from './menu-groups.js';
import { decideRedirect } from './auth/access-control.js';

const departmentRoles = {
  'Sales & Customer': ['sales', 'chief_accountant', 'planner', 'finance'],
  'Finance Management': ['chief_accountant', 'finance'],
  'Warehouse Management': ['warehouse', 'rd', 'purchasing', 'qc', 'factory_manager'],
  'Production Management': ['planner', 'production', 'factory_manager', 'packing'],
  'Procurement Management': ['purchasing', 'planner', 'chief_accountant', 'finance'],
  'R&D & Product': ['rd', 'planner', 'production', 'warehouse', 'purchasing', 'factory_manager'],
  'Quality Management': ['qc', 'warehouse'],
};

const matchesPath = (path, base) => path === base || path.startsWith(base + '/');
export function assignedProfiles(profile) {
  if (!profile || profile.realPositionCode === 'developer' || !profile.positionRules) {
    return [profile];
  }
  return [
    profile.positionCode,
    ...profile.availablePositions.filter((role) => role !== profile.positionCode),
  ].map((role) => ({
    ...profile,
    positionCode: role,
    menuRules: profile.positionRules[role] ?? {},
  }));
}

export function profileForRoute(state, route, path, accepts = () => true) {
  const operation = menuRouteOperation(path, route.pattern ?? '');
  const group = menuGroups.find(([, , , items]) =>
    items.some(([, base]) => matchesPath(path, base))
  );
  const warehouse = matchesPath(path, '/warehouse/receiving');
  const preferred = warehouse
    ? departmentRoles['Warehouse Management']
    : (departmentRoles[group?.[0]] ?? []);
  const candidates = assignedProfiles(state.profile).filter(
    (profile) =>
      !decideRedirect(route, { ...state, profile }) &&
      roleMenuAllows(profile, path, operation) &&
      accepts(profile)
  );
  return (
    candidates.find((profile) => profile?.positionCode === 'executive') ??
    preferred
      .map((role) => candidates.find((profile) => profile?.positionCode === role))
      .find(Boolean) ??
    candidates[0] ??
    null
  );
}
