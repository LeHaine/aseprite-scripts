----------------------------------------------------------------------
-- Generates a Normal Map by taking a sprite, reducing noise, bluring it, genearting a height map base off the blur,
-- posterize the blur, mask it to the original sprite, and then an optional silhouette normal edge.
----------------------------------------------------------------------

local sprite = app.activeSprite
if not sprite then return end

local srcLayer = app.activeLayer
if not srcLayer then return end

local OUTPUT_LAYER = srcLayer.name .. "_NormalMap"

----------------------------------------------------------------
-- Dialog
----------------------------------------------------------------

local dlg = Dialog("Pixel Sprite Normal Maps Generator")

dlg:separator{ text="Frames" }
dlg:check{ id="allFrames", label="Apply to all frames", selected=true }

dlg:separator{ text="Noise Reduction" }
dlg:number{ id="noiseRadius", label="Window", text="1" }
dlg:number{ id="noiseThreshold", label="Threshold", text="0" }

dlg:separator{ text="Gaussian Blur" }
dlg:number{ id="blurRadius", label="Radius (1–3)", text="1" }

dlg:separator{ text="Normal Map" }
dlg:combobox{
  id="heightChannel",
  label="Height Source",
  options={ "Red", "Green", "Blue" },
  option="Blue"
}

dlg:separator{ text="Posterize" }
dlg:number{ id="steps", label="Steps", text="7" }

dlg:separator{ text="Edge Normals" }
dlg:check{
  id = "edgeNormals",
  label = "Add silhouette normal edges",
  selected = true
}

dlg:button{ text="OK", focus=true }
dlg:button{ text="Cancel" }
dlg:show()

local d = dlg.data
if not d then return end

----------------------------------------------------------------
-- Layer management
----------------------------------------------------------------

local outLayer
for _, l in ipairs(sprite.layers) do
  if l.name == OUTPUT_LAYER then
    outLayer = l
    break
  end
end
if not outLayer then
  outLayer = sprite:newLayer()
  outLayer.name = OUTPUT_LAYER
end

----------------------------------------------------------------
-- Helpers
----------------------------------------------------------------

local function clamp(v,min,max)
  if v < min then return min end
  if v > max then return max end
  return v
end

----------------------------------------------------------------
-- Noise reduction (edge-preserving mean)
----------------------------------------------------------------

local function noiseReduce(img, radius)
  local w,h = img.width,img.height
  local out = Image(w,h,img.colorMode)

  for y=0,h-1 do
    for x=0,w-1 do
      local r,g,b,a,count = 0,0,0,0,0
      local c0 = img:getPixel(x,y)

      for oy=-radius,radius do
        for ox=-radius,radius do
          local px = clamp(x+ox,0,w-1)
          local py = clamp(y+oy,0,h-1)
          local c = img:getPixel(px,py)
          r=r+app.pixelColor.rgbaR(c)
          g=g+app.pixelColor.rgbaG(c)
          b=b+app.pixelColor.rgbaB(c)
          a=a+app.pixelColor.rgbaA(c)
          count=count+1
        end
      end

      out:drawPixel(x,y,
        app.pixelColor.rgba(r/count,g/count,b/count,a/count))
    end
  end

  return out
end

----------------------------------------------------------------
-- Gaussian blur (true, separable)
----------------------------------------------------------------

local function gaussianBlur(src, radius)
  local sigma = radius/2
  local k,sum={},0
  for i=-radius,radius do
    local v = math.exp(-(i*i)/(2*sigma*sigma))
    k[i]=v; sum=sum+v
  end
  for i=-radius,radius do k[i]=k[i]/sum end

  local w,h = src.width,src.height
  local tmp = Image(w,h,src.colorMode)
  local out = Image(w,h,src.colorMode)

  for y=0,h-1 do
    for x=0,w-1 do
      local r,g,b,a=0,0,0,0
      for i=-radius,radius do
        local px=clamp(x+i,0,w-1)
        local c=src:getPixel(px,y)
        local kv=k[i]
        r=r+app.pixelColor.rgbaR(c)*kv
        g=g+app.pixelColor.rgbaG(c)*kv
        b=b+app.pixelColor.rgbaB(c)*kv
        a=a+app.pixelColor.rgbaA(c)*kv
      end
      tmp:drawPixel(x,y,app.pixelColor.rgba(r,g,b,a))
    end
  end

  for y=0,h-1 do
    for x=0,w-1 do
      local r,g,b,a=0,0,0,0
      for i=-radius,radius do
        local py=clamp(y+i,0,h-1)
        local c=tmp:getPixel(x,py)
        local kv=k[i]
        r=r+app.pixelColor.rgbaR(c)*kv
        g=g+app.pixelColor.rgbaG(c)*kv
        b=b+app.pixelColor.rgbaB(c)*kv
        a=a+app.pixelColor.rgbaA(c)*kv
      end
      out:drawPixel(x,y,app.pixelColor.rgba(r,g,b,a))
    end
  end

  return out
end

----------------------------------------------------------------
-- Height → Normal (Sobel)
----------------------------------------------------------------

local function heightToNormal(img, channel)
  local w, h = img.width, img.height
  local out = Image(w, h, img.colorMode)

  local function clamp(v, min, max)
    if v < min then return min end
    if v > max then return max end
    return v
  end

  local function sample(x, y)
    x = clamp(x, 0, w - 1)
    y = clamp(y, 0, h - 1)
    local c = img:getPixel(x, y)
    if channel == "Red" then
      return app.pixelColor.rgbaR(c)
    elseif channel == "Green" then
      return app.pixelColor.rgbaG(c)
    else
      return app.pixelColor.rgbaB(c)
    end
  end

  for y = 0, h - 1 do
    for x = 0, w - 1 do
      local gx =
        -sample(x-1,y-1) -2*sample(x-1,y) -sample(x-1,y+1)
        +sample(x+1,y-1) +2*sample(x+1,y) +sample(x+1,y+1)

      local gy =
        -sample(x-1,y-1) -2*sample(x,y-1) -sample(x+1,y-1)
        +sample(x-1,y+1) +2*sample(x,y+1) +sample(x+1,y+1)

      local nx = clamp(128 + gx / 4, 0, 255)
      local ny = clamp(128 + gy / 4, 0, 255)

      out:drawPixel(x, y, app.pixelColor.rgba(nx, ny, 255, 255))
    end
  end

  return out
end

----------------------------------------------------------------
-- Posterize
----------------------------------------------------------------

local function posterize(img, steps)
  local w,h = img.width,img.height
  local out = Image(w,h,img.colorMode)
  local step = 255/(steps-1)

  for y=0,h-1 do
    for x=0,w-1 do
      local c=img:getPixel(x,y)
      local r=math.floor(app.pixelColor.rgbaR(c)/step+0.5)*step
      local g=math.floor(app.pixelColor.rgbaG(c)/step+0.5)*step
      local b=math.floor(app.pixelColor.rgbaB(c)/step+0.5)*step
      out:drawPixel(x,y, app.pixelColor.rgba(r,g,b,255))
    end
  end

  return out
end

local function applyAlphaMask(src, mask)
  local w, h = src.width, src.height
  local out = Image(w, h, src.colorMode)

  for y = 0, h - 1 do
    for x = 0, w - 1 do
      local mc = mask:getPixel(x, y)
      local ma = app.pixelColor.rgbaA(mc)

      if ma == 0 then
        out:drawPixel(x, y, app.pixelColor.rgba(0, 0, 0, 0))
      else
        out:drawPixel(x, y, src:getPixel(x, y))
      end
    end
  end

  return out
end

local function generateEdgeNormals(maskImg)
  local w, h = maskImg.width, maskImg.height
  local out = Image(w, h, maskImg.colorMode)

  local rgba     = app.pixelColor.rgba
  local rgbaA    = app.pixelColor.rgbaA

  local function alpha(x, y)
    if x < 0 or y < 0 or x >= w or y >= h then
      return 0
    end
    return rgbaA(maskImg:getPixel(x, y))
  end

  for y = 0, h - 1 do
    for x = 0, w - 1 do
      if alpha(x, y) < 255 then
        -- ignore transparent source pixels
      else
        local top, bottom, left, right = 2, 2, 2, 2

        -- top
        if alpha(x, y - 1) < 255 then top = 0
        elseif alpha(x, y - 2) < 255 then top = 1 end

        -- bottom
        if alpha(x, y + 1) < 255 then bottom = 0
        elseif alpha(x, y + 2) < 255 then bottom = 1 end

        -- left
        if alpha(x - 1, y) < 255 then left = 0
        elseif alpha(x - 2, y) < 255 then left = 1 end

        -- right
        if alpha(x + 1, y) < 255 then right = 0
        elseif alpha(x + 2, y) < 255 then right = 1 end

        local x_digit = -right + left
        local y_digit = -top + bottom

        if x_digit ~= 0 or y_digit ~= 0 then
          local nx = x_digit * 32 + 128
          local ny = y_digit * 32 + 128
          local z_digit = math.max(math.abs(x_digit), math.abs(y_digit))
          local nz = z_digit * -32 + 255

          out:drawPixel(x, y, rgba(nx, ny, nz, 255))
        end
        -- else: flat normal → leave transparent
      end
    end
  end

  return out
end

local function compositeNormals(base, overlay)
  local w, h = base.width, base.height
  local out = Image(w, h, base.colorMode)

  for y = 0, h - 1 do
    for x = 0, w - 1 do
      local oc = overlay:getPixel(x, y)
      if app.pixelColor.rgbaA(oc) > 0 then
        out:drawPixel(x, y, oc)
      else
        out:drawPixel(x, y, base:getPixel(x, y))
      end
    end
  end

  return out
end




----------------------------------------------------------------
-- Frame processing
----------------------------------------------------------------

local function processFrame(frame)
  local cel = srcLayer:cel(frame)
  if not cel then return end

  local mask = cel.image

  local img = cel.image
  img = noiseReduce(img, tonumber(d.noiseRadius))
  img = gaussianBlur(img, tonumber(d.blurRadius))
  img = heightToNormal(img, d.heightChannel)
  img = posterize(img, tonumber(d.steps))
  img = applyAlphaMask(img, mask)

  if d.edgeNormals then
    local edge = generateEdgeNormals(mask)
    img = compositeNormals(img, edge)
  end

  local oc = outLayer:cel(frame)
  if oc then
    oc.image = img
    oc.position = cel.position
  else
    sprite:newCel(outLayer, frame, img, cel.position)
  end
end




app.transaction(function()
  if d.allFrames then
    for _,f in ipairs(sprite.frames) do processFrame(f) end
  else
    processFrame(app.activeFrame)
  end
end)
