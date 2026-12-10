import { outstandingInvestorPrincipal, investorPoolBalances } from './investorPool.js'

// Financial totals must include every row, beyond the API's default page size.
export async function readPoolRows(client, table, columns) {
  const rows = []
  const pageSize = 1000
  for (let offset = 0; ; offset += pageSize) {
    const { data, error } = await client.from(table).select(columns).order('id').range(offset, offset + pageSize - 1)
    if (error) throw new Error(error.message)
    rows.push(...data)
    if (data.length < pageSize) return rows
  }
}

export async function loadInvestorPool(client, investors) {
  const [projects, expenses, installments] = await Promise.all([
    readPoolRows(client, 'projects', 'id, name, status, investor_settlement, investor_share_snapshot'),
    readPoolRows(client, 'project_expenses', 'id, project_id, expense_type, amount, funding_partner_id'),
    readPoolRows(client, 'project_installments', 'id, project_id, amount'),
  ])
  const outstanding = outstandingInvestorPrincipal(projects, expenses, installments)
  const sharesByProject = new Map(await Promise.all(outstanding.map(async (project) => {
    if (project.investor_share_snapshot) return [project.id, project.investor_share_snapshot]
    const { data, error } = await client.rpc('project_investor_shares', { p_project_id: project.id })
    if (error) throw new Error(`${project.name}: ${error.message}`)
    return [project.id, data]
  })))
  return investorPoolBalances(investors, outstanding, sharesByProject)
}
