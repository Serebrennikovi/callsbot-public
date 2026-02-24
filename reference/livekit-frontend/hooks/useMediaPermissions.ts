import { useState, useEffect, useCallback } from 'react';

export type PermissionStatus = 'granted' | 'denied' | 'prompt' | 'unknown';

export interface MediaPermissions {
  camera: PermissionStatus;
  microphone: PermissionStatus;
  loading: boolean;
  error: string | null;
}

export interface UseMediaPermissionsReturn extends MediaPermissions {
  checkPermissions: () => Promise<void>;
  requestPermissions: () => Promise<boolean>;
}

/**
 * Hook to check and request media permissions (camera/microphone)
 */
export function useMediaPermissions(): UseMediaPermissionsReturn {
  const [permissions, setPermissions] = useState<MediaPermissions>({
    camera: 'unknown',
    microphone: 'unknown',
    loading: true,
    error: null,
  });

  const checkPermissions = useCallback(async () => {
    setPermissions((prev) => ({ ...prev, loading: true, error: null }));

    try {
      // Not all browsers support permissions API for camera/microphone
      if (navigator.permissions && navigator.permissions.query) {
        const [cameraResult, micResult] = await Promise.allSettled([
          navigator.permissions.query({ name: 'camera' as PermissionName }),
          navigator.permissions.query({ name: 'microphone' as PermissionName }),
        ]);

        const cameraStatus =
          cameraResult.status === 'fulfilled'
            ? (cameraResult.value.state as PermissionStatus)
            : 'unknown';

        const micStatus =
          micResult.status === 'fulfilled'
            ? (micResult.value.state as PermissionStatus)
            : 'unknown';

        setPermissions({
          camera: cameraStatus,
          microphone: micStatus,
          loading: false,
          error: null,
        });
      } else {
        // Fallback: permissions API not supported
        setPermissions({
          camera: 'unknown',
          microphone: 'unknown',
          loading: false,
          error: null,
        });
      }
    } catch (err) {
      // Some browsers throw on permissions.query for camera/mic
      setPermissions({
        camera: 'unknown',
        microphone: 'unknown',
        loading: false,
        error: null,
      });
    }
  }, []);

  const requestPermissions = useCallback(async (): Promise<boolean> => {
    setPermissions((prev) => ({ ...prev, loading: true, error: null }));

    try {
      const stream = await navigator.mediaDevices.getUserMedia({
        video: true,
        audio: true,
      });

      // Stop all tracks after getting permission
      stream.getTracks().forEach((track) => track.stop());

      setPermissions({
        camera: 'granted',
        microphone: 'granted',
        loading: false,
        error: null,
      });

      return true;
    } catch (err) {
      const error = err as DOMException;

      if (error.name === 'NotAllowedError' || error.name === 'PermissionDeniedError') {
        setPermissions({
          camera: 'denied',
          microphone: 'denied',
          loading: false,
          error: 'permission_denied',
        });
      } else if (error.name === 'NotFoundError' || error.name === 'DevicesNotFoundError') {
        setPermissions({
          camera: 'denied',
          microphone: 'denied',
          loading: false,
          error: 'device_not_found',
        });
      } else {
        setPermissions((prev) => ({
          ...prev,
          loading: false,
          error: 'unknown_error',
        }));
      }

      return false;
    }
  }, []);

  useEffect(() => {
    checkPermissions();
  }, [checkPermissions]);

  return {
    ...permissions,
    checkPermissions,
    requestPermissions,
  };
}

export default useMediaPermissions;
