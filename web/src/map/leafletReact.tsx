// The small set of React components the map pages need on top of Leaflet:
// a map container, markers with popups, circles, lines and raster tiles.
// First-party code, written against the public Leaflet API only.
//
// How it works: every component creates its Leaflet object once, adds it to the
// map in an effect and removes it in the cleanup. Because the object outlives a
// cleanup, React StrictMode (mount, unmount, mount) just adds it again. Later
// prop changes are applied to the same object, never by re-creating it. Layers
// of one pane stack in the order they were added, so later siblings are on top.

import L from "leaflet";
import {
  createContext,
  forwardRef,
  useCallback,
  useContext,
  useEffect,
  useLayoutEffect,
  useRef,
  useState,
  type ReactNode,
} from "react";
import { createPortal } from "react-dom";
import {
  classNames,
  definedOnly,
  sameLatLng,
  sameOptions,
  samePath,
  type LatLngPair,
} from "./layerSync";

const MapContext = createContext<L.Map | null>(null);
/** The marker a <Popup> belongs to. */
const PopupOwnerContext = createContext<L.Layer | null>(null);

/** The surrounding map. Only valid below <MapContainer>. */
export function useMap(): L.Map {
  const map = useContext(MapContext);
  if (!map) throw new Error("useMap must be used inside <MapContainer>");
  return map;
}

/** Listens to map events; handlers may change on every render. */
export function useMapEvents(handlers: L.LeafletEventHandlerFnMap): L.Map {
  const map = useMap();
  useHandlers(map, handlers);
  return map;
}

/* --------------------------------- container --------------------------------- */

export interface MapContainerProps {
  /** Start position. Like the options below it is read once, when the map is created. */
  center: LatLngPair;
  zoom: number;
  minZoom?: number;
  maxZoom?: number;
  zoomControl?: boolean;
  scrollWheelZoom?: boolean;
  className?: string;
  children?: ReactNode;
}

/** Owns the Leaflet map. The ref receives the map, and null once it is gone. */
export const MapContainer = forwardRef<L.Map, MapContainerProps>(function MapContainer(
  { className, children, ...options },
  ref,
) {
  const nodeRef = useRef<HTMLDivElement | null>(null);
  const [map, setMap] = useState<L.Map | null>(null);
  const mapRef = useRef<L.Map | null>(null);
  const optionsRef = useRef<L.MapOptions>(options);
  const refRef = useRef(ref);
  refRef.current = ref;

  // The map lives exactly as long as its element, so it is created and removed in
  // the element's ref callback. An effect would not do: StrictMode runs effects
  // twice, and the children would get to see a map that is already removed.
  const attach = useCallback((node: HTMLDivElement | null) => {
    nodeRef.current = node;
    const next = node ? L.map(node, definedOnly(optionsRef.current)) : null;
    const target = refRef.current;
    if (typeof target === "function") target(next);
    else if (target) target.current = next;
    setMap(next);
    mapRef.current?.remove();
    mapRef.current = next;
  }, []);

  // Leaflet keeps its own classes on this element, so React must not rewrite the
  // whole attribute when className changes; only our classes are swapped.
  const [initialClass] = useState(className);
  const appliedClass = useRef(className);
  useLayoutEffect(() => {
    if (appliedClass.current === className) return;
    const list = nodeRef.current!.classList;
    list.remove(...classNames(appliedClass.current));
    list.add(...classNames(className));
    appliedClass.current = className;
  }, [className]);

  return (
    <div ref={attach} className={initialClass}>
      {map ? <MapContext.Provider value={map}>{children}</MapContext.Provider> : null}
    </div>
  );
});

/* ------------------------------- shared plumbing ------------------------------- */

/** Subscribes once per event name and always calls the handler of the latest render. */
function useHandlers(target: L.Evented, handlers: L.LeafletEventHandlerFnMap | undefined): void {
  const latest = useRef(handlers);
  latest.current = handlers;
  const names = Object.keys(handlers ?? {}).sort().join(" ");
  useEffect(() => {
    if (!names) return;
    const call = (name: string) => (event: unknown) => {
      const current = latest.current as Record<string, ((e: unknown) => void) | undefined> | undefined;
      current?.[name]?.(event);
    };
    const listeners: L.LeafletEventHandlerFnMap = Object.fromEntries(
      names.split(" ").map((name) => [name, call(name)]),
    );
    target.on(listeners);
    return () => {
      target.off(listeners);
    };
  }, [target, names]);
}

/** Creates a layer once and keeps it on the map while the component is mounted. */
function useLayer<T extends L.Layer>(create: () => T, handlers?: L.LeafletEventHandlerFnMap): T {
  const map = useMap();
  const [layer] = useState(create);
  // Before adding: a layer can fire events while it is being added.
  useHandlers(layer, handlers);
  useEffect(() => {
    map.addLayer(layer);
    return () => {
      map.removeLayer(layer);
    };
  }, [map, layer]);
  return layer;
}

/** Calls apply when value differs from the one the layer has. The first value is set by its constructor. */
function useApply<T>(value: T, same: (a: T, b: T) => boolean, apply: (value: T) => void): void {
  const applied = useRef(value);
  useEffect(() => {
    if (same(applied.current, value)) return;
    applied.current = value;
    apply(value);
  });
}

/* ----------------------------------- layers ----------------------------------- */

interface LayerProps {
  eventHandlers?: L.LeafletEventHandlerFnMap;
}

export interface TileLayerProps extends LayerProps {
  url: string;
  /** Read once, when the layer is created. */
  attribution?: string;
}

export function TileLayer({ url, attribution, eventHandlers }: TileLayerProps): null {
  const layer = useLayer(() => L.tileLayer(url, definedOnly({ attribution })), eventHandlers);
  useApply(url, Object.is, (v) => layer.setUrl(v));
  return null;
}

export interface MarkerProps extends LayerProps {
  position: LatLngPair;
  icon: L.Icon | L.DivIcon;
  /** Read once, when the marker is created. */
  draggable?: boolean;
  /** Optional <Popup>. */
  children?: ReactNode;
}

export function Marker({ position, icon, draggable, eventHandlers, children }: MarkerProps): JSX.Element {
  const marker = useLayer(() => L.marker(position, definedOnly({ icon, draggable })), eventHandlers);
  // Compared by value: a re-render during a drag must not pull the marker back.
  useApply(position, sameLatLng, (v) => marker.setLatLng(v));
  useApply(icon, Object.is, (v) => marker.setIcon(v));
  return <PopupOwnerContext.Provider value={marker}>{children}</PopupOwnerContext.Provider>;
}

/** Popup of the surrounding marker; Leaflet opens and closes it on click. */
export function Popup({ children }: { children: ReactNode }): JSX.Element {
  const owner = useContext(PopupOwnerContext);
  if (!owner) throw new Error("Popup must be used inside <Marker>");
  const [node] = useState(() => document.createElement("div"));
  const [popup] = useState(() => L.popup().setContent(node));
  const shown = useRef("");

  useEffect(() => {
    owner.bindPopup(popup);
    return () => {
      popup.close();
      owner.unbindPopup();
    };
  }, [owner, popup]);

  // Leaflet measures the content when it opens. Measure again only if an open
  // popup got other content, because update() also pans the map to the popup.
  useEffect(() => {
    if (shown.current === node.innerHTML) return;
    shown.current = node.innerHTML;
    if (popup.isOpen()) popup.update();
  });

  return createPortal(children, node);
}

interface PathProps extends LayerProps {
  pathOptions?: L.PathOptions;
}

function useStyle(layer: L.Path, pathOptions: L.PathOptions = {}): void {
  useApply(pathOptions, sameOptions, (v) => layer.setStyle(definedOnly(v)));
}

export interface PolylineProps extends PathProps {
  positions: LatLngPair[];
}

export function Polyline({ positions, pathOptions, eventHandlers }: PolylineProps): null {
  const line = useLayer(() => L.polyline(positions, definedOnly({ ...pathOptions })), eventHandlers);
  useApply(positions, samePath, (v) => line.setLatLngs(v));
  useStyle(line, pathOptions);
  return null;
}

export interface CircleProps extends PathProps {
  center: LatLngPair;
  /** Meters for <Circle>, pixels for <CircleMarker>. */
  radius: number;
  /** false lets clicks through. Read once, when the layer is created. */
  interactive?: boolean;
}

function useCircle(
  make: (center: LatLngPair, options: L.CircleMarkerOptions & { radius: number }) => L.CircleMarker,
  { center, radius, interactive, pathOptions, eventHandlers }: CircleProps,
): void {
  const circle = useLayer(
    () => make(center, definedOnly({ ...pathOptions, interactive, radius })),
    eventHandlers,
  );
  useApply(center, sameLatLng, (v) => circle.setLatLng(v));
  useApply(radius, Object.is, (v) => circle.setRadius(v));
  useStyle(circle, pathOptions);
}

export function Circle(props: CircleProps): null {
  useCircle((center, options) => L.circle(center, options), props);
  return null;
}

export function CircleMarker(props: CircleProps): null {
  useCircle((center, options) => L.circleMarker(center, options), props);
  return null;
}
