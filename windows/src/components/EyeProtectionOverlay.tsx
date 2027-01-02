import React, { useEffect, useState } from 'react';
import { computeEyeProtectionOpacity } from '../lib/theme';
import type { EyeProtectionSettings } from '../lib/types';

interface EyeProtectionOverlayProps {
  settings: EyeProtectionSettings;
  isDarkSurface: boolean;
}

export const EyeProtectionOverlay: React.FC<EyeProtectionOverlayProps> = ({
  settings,
  isDarkSurface,
}) => {
  const [now, setNow] = useState<Date>(() => new Date());

  useEffect(() => {
    setNow(new Date());
    if (!settings.schedule.isEnabled) {
      return;
    }
    // Re-evaluate daily schedule every 60 seconds (matching iOS EyeProtectionController)
    const timer = window.setInterval(() => {
      setNow(new Date());
    }, 60_000);
    return () => window.clearInterval(timer);
  }, [settings.schedule.isEnabled, settings.schedule.startMinutes, settings.schedule.endMinutes]);

  const opacity = computeEyeProtectionOpacity(settings, isDarkSurface, now);
  if (opacity <= 0.0001) {
    return null;
  }

  const style: React.CSSProperties = isDarkSurface
    ? {
        backgroundColor: `rgba(255, 173, 61, ${opacity.toFixed(4)})`,
      }
    : {
        backgroundColor: '#FFB847',
        opacity,
        mixBlendMode: 'multiply',
      };

  return (
    <div
      className="eye-protection-overlay"
      data-testid="eye-protection-overlay"
      aria-hidden="true"
      style={style}
    />
  );
};
