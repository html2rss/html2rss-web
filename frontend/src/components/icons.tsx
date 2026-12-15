import type { ComponentChildren } from 'preact';

function Icon({
  size,
  width,
  className,
  children,
}: {
  size: number;
  width: string;
  className?: string;
  children: ComponentChildren;
}) {
  return (
    <svg
      class={className}
      width={size}
      height={size}
      viewBox={`0 0 ${size} ${size}`}
      fill="none"
      stroke="currentColor"
      stroke-width={width}
      stroke-linecap="round"
      stroke-linejoin="round"
      aria-hidden="true"
    >
      {children}
    </svg>
  );
}

export const ArrowIcon = () => (
  <Icon size={20} width="2">
    <path d="M4 10h11M11 5l5 5-5 5" />
  </Icon>
);

export const SpinnerIcon = () => (
  <Icon size={20} width="2" className="icon-spinner">
    <circle cx="10" cy="10" r="7" stroke-opacity=".25" />
    <path d="M10 3a7 7 0 0 1 7 7" />
  </Icon>
);

export const AlertIcon = () => (
  <Icon size={20} width="1.75">
    <circle cx="10" cy="10" r="7.5" />
    <path d="M10 6v5" />
    <circle cx="10" cy="13.75" r="1" fill="currentColor" stroke="none" />
  </Icon>
);

export const CheckIcon = () => (
  <Icon size={14} width="2">
    <path d="M2.5 7.5l3 3 6-7" />
  </Icon>
);

export const ChevronIcon = () => (
  <Icon size={16} width="1.75">
    <path d="M4 6l4 4 4-4" />
  </Icon>
);

export const CloseIcon = () => (
  <Icon size={16} width="1.75">
    <path d="M4 4l8 8M12 4l-8 8" />
  </Icon>
);
