<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Factories\HasFactory;
use Illuminate\Database\Eloquent\Model;

#[\Illuminate\Database\Eloquent\Attributes\WithoutTimestamps]
class Randonnee extends Model
{
    use HasFactory;

    #[\Override]
    protected $primaryKey = 'code_Randonnees';

    public function guide()
    {
        return $this->belongsTo(Guide::class, 'code_Guides');
    }
}
