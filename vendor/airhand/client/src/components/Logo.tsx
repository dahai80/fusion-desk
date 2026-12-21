// Use the same inline mark as the login form. The packaged console ships
// index.html and hashed assets, without the upstream public/icon.svg.
export function Logo({ size = 28 }: { size?: number }) {
  return (
    <svg className="logo" width={size} height={size} viewBox="0 0 24 24" fill="none" stroke="currentColor"
      strokeWidth="1.7" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
      <rect x="2" y="3" width="20" height="14" rx="3" />
      <path d="M12 17v4M8 21h8M7 10h10m-3-3 3 3-3 3" />
    </svg>
  );
}
