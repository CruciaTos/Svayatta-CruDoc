// One line-icon set for the site and the app screens on it.
const P = {
  plus: <path d="M12 5v14M5 12h14" />,
  grid: <><rect x="4" y="4" width="6.5" height="6.5" rx="1.8" /><rect x="13.5" y="4" width="6.5" height="6.5" rx="1.8" /><rect x="4" y="13.5" width="6.5" height="6.5" rx="1.8" /><rect x="13.5" y="13.5" width="6.5" height="6.5" rx="1.8" /></>,
  calendar: <><rect x="4" y="5.5" width="16" height="14.5" rx="3" /><path d="M4 10h16M8.5 3.5v4M15.5 3.5v4" /></>,
  tasks: <><rect x="5" y="4.5" width="14" height="16" rx="3" /><path d="M9 3.5h6v2.5H9zM9 13.5l2 2 4-4" /></>,
  people: <><circle cx="9.5" cy="8.5" r="3.5" /><path d="M3.5 19.5a6 6 0 0 1 12 0M15.5 5.3a3.5 3.5 0 0 1 0 6.4M17.5 14.6a6 6 0 0 1 3 4.9" /></>,
  mic: <><rect x="9" y="3.5" width="6" height="11" rx="3" /><path d="M5.5 11.5a6.5 6.5 0 0 0 13 0M12 18v2.5" /></>,
  box: <path d="M12 3.5l7.5 4.2v8.6L12 20.5l-7.5-4.2V7.7zM4.5 7.7L12 12l7.5-4.3M12 12v8.5" />,
  rupee: <path d="M7 5h10M7 9.5h10M7 5h3.2a4.5 4.5 0 0 1 0 9H7l7 6" />,
  megaphone: <path d="M4 10v4l3 .5V9.5zM7 9.5l9-4.5v14l-9-4.5M8.5 15l1 4.5M19 10a3 3 0 0 1 0 4" />,
  tooth: <path d="M8 4c1.6 0 2.6.9 4 .9S14.4 4 16 4c2.6 0 4 2 4 4.6 0 3.4-1.8 4.4-2.2 7.4-.3 2.4-.8 4.5-2.2 4.5-1.9 0-1.3-5.5-3.6-5.5S10.3 20.5 8.4 20.5c-1.4 0-1.9-2.1-2.2-4.5C5.8 13 4 12 4 8.6 4 6 5.4 4 8 4z" />,
  body: <><circle cx="12" cy="5" r="2" /><path d="M5 9.5c2.5 1 4.5 1.2 7 1.2s4.5-.2 7-1.2M10 10.5V15l-1.5 5.5M14 10.5V15l1.5 5.5" /></>,
  leaf: <path d="M5 19c0-9 5-14 14.5-14C19.5 14.5 14 19 8 18M5 19c2-5 5-8 9-10" />,
  folder: <path d="M4 7.5A2.5 2.5 0 0 1 6.5 5H10l2 2.5h5.5A2.5 2.5 0 0 1 20 10v6.5a2.5 2.5 0 0 1-2.5 2.5h-11A2.5 2.5 0 0 1 4 16.5z" />,
  phone: <path d="M7.2 4h2.6l1.4 4-2 1.3a10 10 0 0 0 5.5 5.5l1.3-2 4 1.4v2.6a2.2 2.2 0 0 1-2.4 2.2A15.5 15.5 0 0 1 5 6.4 2.2 2.2 0 0 1 7.2 4z" />,
  search: <><circle cx="11" cy="11" r="6" /><path d="M15.5 15.5L20 20" /></>,
  check: <path d="M5.5 12.5l4 4 9-9.5" />,
  clock: <><circle cx="12" cy="12" r="8" /><path d="M12 7.5V12l3 2" /></>,
  scan: <path d="M4 8.5V6.5A2.5 2.5 0 0 1 6.5 4h2M15.5 4h2A2.5 2.5 0 0 1 20 6.5v2M20 15.5v2a2.5 2.5 0 0 1-2.5 2.5h-2M8.5 20h-2A2.5 2.5 0 0 1 4 17.5v-2M8 10h8M8 14h5" />,
  bell: <path d="M6 16.5V11a6 6 0 0 1 12 0v5.5l1.5 1.5h-15zM10 20.5h4" />,
  spark: <path d="M12 4l1.9 5.1L19 11l-5.1 1.9L12 18l-1.9-5.1L5 11l5.1-1.9zM19 4v3M17.5 5.5h3" />,
  lock: <><rect x="5" y="10.5" width="14" height="9.5" rx="3" /><path d="M8 10.5V8a4 4 0 0 1 8 0v2.5" /></>,
  arrow: <path d="M5 12h14M13 6l6 6-6 6" />,
  chev: <path d="M7 10l5 5 5-5" />,
  undo: <path d="M8.5 5L4.5 9l4 4M4.5 9H14a5 5 0 0 1 0 10h-4" />,
  file: <><path d="M7 3.5h7l4.5 4.5v12.5H7A1.5 1.5 0 0 1 5.5 19V5A1.5 1.5 0 0 1 7 3.5z" /><path d="M14 3.5V8h4.5M9 12.5h6M9 16h4" /></>,
  chat: <path d="M12 4.5c4.7 0 8 3 8 7s-3.3 7-8 7c-1 0-2-.1-2.900-.4L5 20l.9-3.700C4.700 15 4 13.400 4 11.500c0-4 3.300-7 8-7z" />,
  pin: <><path d="M12 20.500c4.300-4.200 6.500-7.500 6.500-10.300a6.500 6.500 0 0 0-13 0c0 2.800 2.200 6.100 6.500 10.300z" /><circle cx="12" cy="10.200" r="2.300" /></>,
  drag: <path d="M8 8l-4 4 4 4M16 8l4 4-4 4M4 12h16" />,
}
export default function Icon({ n, s = 1.25, w = 1.6 }) {
  return (
    <svg className="ic" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={w} strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" style={{ width: s + 'em', height: s + 'em' }}>
      {P[n]}
    </svg>
  )
}
