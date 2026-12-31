// The in-report how-to. It names only the pages this run produced, and lists the
// rest with what would add them, so a reader never looks for a missing tab.
const guidePages = {
  briefing: ['See what to fix first, what Microsoft switches off soon, the pass rates and what was collected.'],
  explore: ['Search and filter every check, then open one for its evidence, fix and framework mappings.', 'check results'],
  actions: ['Plan remediation by Now, Next and Later, and record decisions.', 'check results'],
  'conditional-access': ['Compare policy coverage, trace exclusions and simulate a policy change.', 'Conditional Access policy data'],
  sharepoint: ['Investigate broad access and prepare site owner tasks.', 'SharePoint review data'],
  inventory: ['Browse users, groups, devices, mailboxes and apps, and review accounts.', 'the Inventory section'],
  'outside-access': ['See who outside your organization has a way in, and whether it is still used.'],
  'ai-agents': ['See which AI agents have an identity in your tenant, what they can reach and who is responsible.'],
  'value-opportunity': ['See which features in your licenses are in use, which seats to review and when subscriptions end.', 'the Value Opportunity section, included in -Comprehensive'],
  'secure-score': ['See what Microsoft measures on your devices and in on-premises Active Directory, and where its answer differs from a finding.', 'Secure Score items from Defender for Endpoint or Defender for Identity'],
  compliance: ['Review gaps against CIS, NIST, SOC 2 and other standards, and compare Intune policies with device baselines.', 'framework mappings'],
  changes: ['See new accounts, roles and access, and which results changed since an earlier baseline.', 'an earlier baseline'],
  assessment: ['Check collection gaps, permissions, source tables and run details.'],
};
const guideSteps = [
  {title:'Check the scope', link:'See what was collected', view:'assessment', state:{tab:'collection'},
    text:<>See which sections ran, which have gaps and which were left out. A missing result is not a pass. The clipboard icon beside <b>Export</b> opens these details from any page.</>},
  {title:'Pick a priority', link:'Open the Briefing', view:'briefing', needs:'explore',
    text:<>Read <b>Top priority</b>, then expand a group under <b>Where to start</b> to see its checks.</>},
  {title:'Verify the evidence', link:'Browse findings', view:'explore',
    text:<>Open a finding to compare the current and recommended settings. Its <b>Evidence</b> tab shows what was observed.</>},
  {title:'Plan the fix', link:'Open the action plan', view:'actions', needs:'explore',
    text:<>On <b>Findings</b>, open the <b>Actions</b> tab to assign owners, record tickets and adjust the timing.</>},
  {title:'Save your work',
    text:<>Choose <b>Export</b>, then <b>Save working copy</b>. Your plan and decisions are lost when you close the report unless you save a copy. To share the results, send the <b>Client summary</b> with the full report. It has the top priorities and next steps. For someone who prefers a document to read from front to back, print the <b>Full PDF report</b>.</>},
];

// Where a page sits when it is not an entry of its own in the menu.
function guidePlace(sections, id) {
  if (id === 'assessment') return 'Icon beside Export';
  if (id === 'actions' && sections.pages.explore) return 'Tab on ' + pageLabels.explore;
  const group = reportMenu(sections).find(entry => entry.items?.some(item => item.view === id));
  return group && group.label + ' menu';
}

// What would add a missing page. A run from before the page existed has the section's files,
// but not the results the page shows, so running the section is not the missing step.
function guideNeeds(model, id) {
  const older = id === 'value-opportunity' && model.sources.some(src => src?.section === 'ValueOpportunity');
  return older ? 'a new assessment, because this run has no results for it' : guidePages[id][1];
}

function ReportGuide({model, navigate, sections}) {
  const {pages} = sections;
  const listed = Object.entries(pageLabels).filter(([id]) => guidePages[id]);
  const missing = listed.filter(([id]) => !pages[id]);
  // Outside access and AI agents are tabs on Inventory, but the menu lists them by name.
  const present = listed.filter(([id]) => pages[id]).flatMap(([view, label]) =>
    [{view, label}, ...tenantItems(sections).filter(item => item.view === view && item.tab)]);
  const steps = guideSteps.filter(step => [step.needs, step.view].every(id => !id || pages[id]));
  return <section className="guide" aria-label="Report guide">
    <div>
      <h1>How to use this report</h1>
      <p>This report shows how your Microsoft 365 settings compare with recommended security settings. It works offline, and nothing you do here changes your tenant.</p>
    </div>
    <section aria-labelledby="guide-start">
      <h2 id="guide-start">Where to start</h2>
      <ol className="guide-steps">{steps.map(({title, text, link, view, state}) => <li className="card" key={title}>
        <h3>{title}</h3>
        <p>{text}</p>
        {link && <button className="shell-link" onClick={() => navigate(view, state)}>{link} <ShellIcon name="forward" size={15}/></button>}
      </li>)}</ol>
    </section>
    <div className="guide-reference">
      <section aria-labelledby="guide-pages">
        <h2 id="guide-pages">What each page is for</h2>
        <dl>{present.map(({view, tab, label}) => <div key={label}>
          <dt><button className="shell-link" onClick={() => navigate(view, tab && {tab})}>{label}</button>
            {guidePlace(sections, view) && <small>{guidePlace(sections, view)}</small>}</dt>
          <dd>{guidePages[tab || view][0]}</dd>
        </div>)}</dl>
        {missing.length > 0 && <p className="guide-missing"><strong>Not in this report:</strong>{' '}
          {missing.map(([id, label]) => label + ' (needs ' + guideNeeds(model, id) + ')').join(', ')}.</p>}
      </section>
      <section aria-labelledby="guide-results">
        <h2 id="guide-results">How to read the results</h2>
        <ResultKey/>
      </section>
    </div>
    <p>To find a check, control or page from anywhere, press <kbd>Ctrl K</kbd> or <kbd>/</kbd>.</p>
  </section>;
}
reportViews.guide = ReportGuide;
