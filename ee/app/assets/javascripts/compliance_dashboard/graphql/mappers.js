export function mapProjects(nodes = []) {
  return nodes.map((node) => {
    return {
      ...node,
      complianceFrameworks: node.complianceFrameworks?.nodes ?? [],
    };
  });
}
