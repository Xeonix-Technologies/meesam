"use client";
import Link from "next/link";
import { usePathname } from "next/navigation";
import type { ReactNode } from "react";

/** Side-navigation item that marks itself current when the path is under its href. */
export function NavLink({ href, children, exact, sub, latin }: { href: string; children: ReactNode; exact?: boolean; sub?: boolean; /** the trademark's name is not in Arabic script: on Arabic pages it stands at the left edge */ latin?: boolean }) {
  const path = usePathname() ?? "";
  const on = path === href || (!exact && path.startsWith(`${href}/`));
  const cls = `ms-nav__item${sub ? " nav-sub" : ""}${latin ? " nav-sub--latin" : ""}${on ? " is-on" : ""}`;
  return <Link href={href} className={cls} aria-current={on ? "page" : undefined}>{children}</Link>;
}
