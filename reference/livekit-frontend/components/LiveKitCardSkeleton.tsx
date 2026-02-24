/**
 * LiveKit Card Skeleton
 *
 * Skeleton placeholder for instant render while room is being created.
 * Matches LiveKitDevappCard layout for smooth transition.
 */

import React from 'react';
import { Skeleton } from '@/components/ui/skeleton';

export const LiveKitCardSkeleton: React.FC = () => {
  return (
    <div className="space-y-3 animate-pulse">
      {/* Topic row */}
      <div className="flex items-start justify-between gap-2">
        <div className="flex-1 min-w-0">
          <Skeleton className="h-5 w-32" />
          <div className="flex items-center gap-2 mt-1">
            <Skeleton className="h-3.5 w-3.5 rounded-full" />
            <Skeleton className="h-4 w-24" />
          </div>
        </div>
        <Skeleton className="h-5 w-16 rounded-full" />
      </div>

      {/* Action buttons row */}
      <div className="flex gap-2">
        <Skeleton className="h-9 flex-1 rounded-md" />
        <Skeleton className="h-9 flex-1 rounded-md" />
      </div>
    </div>
  );
};

export default LiveKitCardSkeleton;
